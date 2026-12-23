using module ..\modules\Classes.psm1

# Azure Virtual Desktop rights on the routes beside card 265 (audit finding 17, second part). Microsoft 365 E3, E5 and Business Premium
# give a person access rights to Windows 10/11 Enterprise on Azure Virtual Desktop; Office 365 E1, Business Standard, Business Basic and an
# Exchange Online plan alone do not, and the audit has no record of that use. A booked card that makes such a move is held unless another
# license is verified to keep the rights. Every account, name and value here is synthetic.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
    $script:all = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:actions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..\remediation\RemediationActions.json')
    $script:upn = 'avduser@test.invalid'
    $script:vdaPlan = 'Virtualization Rights for Windows 10 (E3/E5+VDA)'

    # A member who reads and sends mail and chats in Teams, with no desktop Office use and a small mailbox: cards 255 and 260 are clear.
    function script:New-RouteCtx([string[]]$Skus, [scriptblock]$Set) {
        $c = [UserContext]::new()
        $c.UPN = $script:upn; $c.IsLicensed = $true; $c.IsAccountEnabled = $true
        $c.CaPolicies = ''; $c.RiskPolicies = ''; $c.MdoPolicyCoverage = ''
        $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'; $c.ForwardingTarget = ''; $c.ArchiveStatus = 'None'
        $c.SignInDataLoaded = $true; $c.LastSignIn = '2025-03-01'; $c.DaysSinceSignIn = 3
        $c.SkuList = $Skus; $c.AssignedSkus = $Skus -join '; '
        $c.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:sku.SuiteIncludes
        [decimal]$monthly = 0; foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $c.MonthlyCost = $monthly; $c.AnnualCost = [math]::Round($monthly * 12, 2)
        $c.Email = [pscustomobject]@{ 'Send Count' = '20'; 'Receive Count' = '50'; 'Read Count' = '40' }
        $c.EmailSend = 20; $c.EmailReceive = 50; $c.EmailRead = 40
        $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '1048576' }; $c.MailboxSizeMB = 1
        $c.TeamsChatMsg = 12; $c.HasAnyActivity = $true; $c.ActiveUser = $true
        if ($Set) { & $Set $c }
        $c
    }
    function script:New-RouteTenant([hashtable]$OffPlans = @{}) {
        $off = @{}; if ($OffPlans.Count) { $off[$script:upn] = $OffPlans }
        @{ SkuData = $script:sku; AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'TeamsDeviceData', 'EmailAppUsageData')
           ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; ManagedDevicesLoaded = $true
           UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $off; Lookups = @{ Activations = @{} }; ExoConnected = $true; TenantFamily = 'Enterprise'
           ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0
                               DlpUserScope = @{}; DlpSenderGroups = @{}
                               DlpIdentityUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:upn), [StringComparer]::OrdinalIgnoreCase) } }
    }
    # The whole chain: all scenarios, the exported row, the remediation plan.
    function script:Get-RouteRun([string[]]$Skus, $Tenant = (script:New-RouteTenant), [scriptblock]$Set) {
        $ctx = script:New-RouteCtx $Skus $Set
        $recs = @(Invoke-Scenarios $script:all $ctx $Tenant)
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory $recs) -SkuInventoryData @{}
        $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        @{ Recs = $recs; Row = $row; Csv = $csv[0]; Plan = $plan; Packages = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }) }
    }
    function script:Get-Card($Run, [string]$Tag) { @($Run.Recs | Where-Object Tag -eq $Tag) }
    function script:Assert-RouteHeld($Rec, [string]$SourceName, [string]$TargetName, [string]$Amount) {
        $Rec | Should -Not -BeNullOrEmpty
        $Rec.Savings | Should -BeOfType ([decimal])
        $Rec.Savings | Should -Be 0d
        $Rec.Tier | Should -Be 2
        $Rec.Confidence | Should -Be 'Review'
        $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $Rec.Metadata.ContainsKey('PlanTargetSku') | Should -BeFalse
        $Rec.Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeTrue
        $Rec.Text | Should -BeLikeExactly "*$SourceName includes access rights to Windows 10/11 Enterprise on Azure Virtual Desktop; $TargetName does not, and no other license on this account is shown to keep them.*"
        $Rec.Text | Should -Match 'The audit cannot see Azure Virtual Desktop use, so confirm that the user does not use it or holds another eligible license before any change\.'
        $Rec.Text | Should -Match "would otherwise save about .$([regex]::Escape($Amount))/yr -- shown for comparison only and not booked here"
        $Rec.Text | Should -Not -Match 'Potential (annual )?savings|would reduce spend|would free|NOTE: keep'
    }
    # Two stand-in scenarios, to put a chosen card before or after the one under test.
    function script:New-StubScenario([string]$Tag, [int]$Priority, [scriptblock]$Evaluate) {
        @{ Tag = $Tag; Category = 'Stub'; Tier = 2; Confidence = 'Medium'; Priority = $Priority; DependsOn = @(); Evaluate = $Evaluate }
    }
    $script:moveE3 = {
        param($ctx, $priorResults, $tenant)
        $r = [Recommendation]::new(); $r.Tag = 'E3_TO_E1'; $r.Savings = 371.64d; $r.Tier = 2; $r.Confidence = 'Medium'
        $r.Text = 'Holds Microsoft 365 E3 with no desktop Office use. Potential annual savings: EUR 371.64'
        $r.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3'); $r
    }
}

Describe 'A booked move off a suite with Azure Virtual Desktop rights is held where no other license keeps them' {
    It 'holds <Name> at EUR 0 with the amount as a comparison, and files no package' -ForEach @(
        @{ Name = 'card 255 on Microsoft 365 E3'; Skus = @('SPE_E3'); Tag = 'E3_TO_E1'; Source = 'Microsoft 365 E3'; Target = 'Office 365 E1'; Amount = '371.64' }
        @{ Name = 'card 260 on Business Premium'; Skus = @('SPB'); Tag = 'BIZ_PREMIUM_WASTE'; Source = 'Microsoft 365 Business Premium'; Target = 'Microsoft 365 Business Standard'; Amount = '76.32' }
    ) {
        $run = script:Get-RouteRun $Skus
        $card = script:Get-Card $run $Tag
        $card.Count | Should -Be 1
        script:Assert-RouteHeld $card[0] $Source $Target $Amount
        "$($run.Csv.'Estimated Annual Savings (EUR)')" | Should -BeIn @('0', '0.00')
        "$($run.Csv.'Remediation Ineligible Tags')" | Should -Match $Tag
        @($run.Packages | Where-Object { $_.Tags -contains $Tag }).Count | Should -Be 0
        ConvertTo-StableDecimal $run.Plan.TargetLicense.CommittedAnnualEUR | Should -Be 0d
    }

    It 'holds every tag of the list through the same step: <Tag> to <Target>' -ForEach @(
        @{ Tag = 'E3_TO_E1'; Source = 'SPE_E3'; Target = $null }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Source = 'SPE_E5'; Target = $null }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Source = 'SPB'; Target = $null }
        @{ Tag = 'BIZ_DOWNGRADE'; Source = 'SPB'; Target = $null }
        @{ Tag = 'FRONTLINE'; Source = 'SPE_E3'; Target = 'M365_F1' }
        @{ Tag = 'FRONTLINE_RESCUE'; Source = 'SPB'; Target = 'STANDARDPACK' }
        @{ Tag = 'FRONTLINE'; Source = 'Microsoft_365_E3_(no_Teams)'; Target = 'DESKLESSPACK' }
    ) {
        $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Savings = [decimal]100; $rec.Tier = 2; $rec.Confidence = 'Medium'; $rec.Text = 'A move. Potential annual savings: EUR 100.00'
        $rec.Metadata['FlaggedSkus'] = [string[]]@($Source)
        if ($Target) { $rec.Metadata['PlanTargetSku'] = $Target }
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @($Source)) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 0d
        $rec.Confidence | Should -Be 'Review'
        $rec.Metadata['RemediationIneligible'] | Should -BeTrue
        @($rec.Metadata['AvdRightsBlockedSkus']) | Should -Be @($Source)
        $rec.Tag | Should -Be $(if ($Tag -like 'FRONTLINE*') { 'FRONTLINE_BLOCKED' } else { $Tag })
    }
}

Describe 'No question where the license has no such right or the new plan keeps it' {
    It 'leaves card 255 on Office 365 E3 at EUR 226.56 without a word on Azure Virtual Desktop' {
        $card = script:Get-Card (script:Get-RouteRun @('ENTERPRISEPACK')) 'E3_TO_E1'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 226.56d
        $card[0].Confidence | Should -Be 'Medium'
        $card[0].Text | Should -Not -Match 'Azure Virtual Desktop'
    }
    It 'leaves card 080 to Microsoft 365 F3 booked: <Sku>' -ForEach @(@{ Sku = 'SPE_E3'; Amount = 366.96d }, @{ Sku = 'SPB'; Amount = 120.12d }) {
        $run = script:Get-RouteRun @($Sku) -Set { param($c) $c.UsesWeb = $true; $c.WebApps = @('Word'); $c.TeamsUsesWeb = $true }
        $card = script:Get-Card $run 'FRONTLINE'
        $card.Count | Should -Be 1
        $card[0].Metadata['PlanTargetSku'] | Should -Be 'SPE_F1' -Because 'non-vacuity: the plan is Microsoft 365 F3'
        $card[0].Savings | Should -Be $Amount
        $card[0].Text | Should -Not -Match 'Azure Virtual Desktop'
    }
    It 'asks nothing of <Tag> from <Source> to <Target>' -ForEach @(
        @{ Tag = 'E3_TO_BP'; Source = 'SPE_E3'; Target = $null }
        @{ Tag = 'E3_TO_E1'; Source = 'ENTERPRISEPACK'; Target = $null }
        @{ Tag = 'E3_TO_E1'; Source = 'Office_365_E3_(no_Teams)'; Target = $null }
        @{ Tag = 'BIZ_DOWNGRADE'; Source = 'O365_BUSINESS_PREMIUM'; Target = $null }
        @{ Tag = 'E1_TO_BASIC'; Source = 'STANDARDPACK'; Target = $null }
        @{ Tag = 'FRONTLINE'; Source = 'SPE_E5'; Target = 'SPE_F1' }
        @{ Tag = 'FRONTLINE'; Source = 'SPE_E5'; Target = 'Microsoft_365_F3_EEA_(no_Teams)' }
        @{ Tag = 'FRONTLINE_RESCUE'; Source = 'SPE_E5'; Target = 'SPE_E3' }
        @{ Tag = 'FRONTLINE_DOWNGRADE'; Source = 'STANDARDPACK'; Target = 'M365_F1' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Source = 'SPE_E3_RPA1'; Target = $null }
        @{ Tag = 'A_TAG_NOT_IN_THE_LIST'; Source = 'SPE_E3'; Target = 'STANDARDPACK' }
    ) {
        $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Savings = [decimal]100; $rec.Tier = 2; $rec.Confidence = 'Medium'; $rec.Text = 'A move. Potential annual savings: EUR 100.00'
        $rec.Metadata['FlaggedSkus'] = [string[]]@($Source)
        if ($Target) { $rec.Metadata['PlanTargetSku'] = $Target }
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @($Source)) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 100d
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Be 'A move. Potential annual savings: EUR 100.00'
        $rec.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'reads the right off the catalogue, not off a name: <Sku> is <Carries>' -ForEach @(
        @{ Sku = 'SPE_E3'; Carries = $true }, @{ Sku = 'SPE_E5'; Carries = $true }, @{ Sku = 'SPB'; Carries = $true }, @{ Sku = 'SPE_F1'; Carries = $true }
        @{ Sku = 'Microsoft_365_E3_(no_Teams)'; Carries = $true }, @{ Sku = 'Microsoft_365_E5_(no_Teams)'; Carries = $true }, @{ Sku = 'Microsoft_365_Business_Premium_(no_Teams)'; Carries = $true }
        @{ Sku = 'WIN10_VDA_E3'; Carries = $true }, @{ Sku = 'WIN10_PRO_ENT_SUB'; Carries = $true }
        @{ Sku = 'WIN10_ENT_A3_FAC'; Carries = $true }, @{ Sku = 'WIN10_ENT_A3_STU'; Carries = $true }, @{ Sku = 'WIN10_ENT_A5_FAC'; Carries = $true }
        @{ Sku = 'ENTERPRISEPACK'; Carries = $false }, @{ Sku = 'ENTERPRISEPREMIUM'; Carries = $false }, @{ Sku = 'O365_BUSINESS_PREMIUM'; Carries = $false }
        @{ Sku = 'O365_BUSINESS_ESSENTIALS'; Carries = $false }, @{ Sku = 'STANDARDPACK'; Carries = $false }, @{ Sku = 'M365_F1'; Carries = $false }
        @{ Sku = 'DESKLESSPACK'; Carries = $false }, @{ Sku = 'EXCHANGESTANDARD'; Carries = $false }
        @{ Sku = 'SPE_E3_RPA1'; Carries = $false }, @{ Sku = 'Microsoft_Teams_Rooms_Pro'; Carries = $false }
        @{ Sku = 'DEVELOPERPACK_E5'; Carries = $false }, @{ Sku = 'M365_E5_SUITE_COMPONENTS'; Carries = $false }
        @{ Sku = 'SOMETHING_PREMIUM_E3'; Carries = $false }, @{ Sku = ''; Carries = $false }
    ) {
        Test-LoaSkuCarriesAvdRight -Sku $Sku -SkuData $script:sku | Should -Be $Carries
    }
}

Describe 'A verified license keeps the amount and is named' {
    It 'books card 255 at EUR 371.64 beside <Keeper> and names it' -ForEach @(
        @{ Keeper = 'WIN10_VDA_E3' }, @{ Keeper = 'WIN10_PRO_ENT_SUB' }, @{ Keeper = 'WIN_ENT_E5' }, @{ Keeper = 'SPB' }
        @{ Keeper = 'WIN10_ENT_A3_FAC' }, @{ Keeper = 'WIN10_ENT_A3_STU' }, @{ Keeper = 'WIN10_ENT_A5_FAC' }
    ) {
        $run = script:Get-RouteRun @('SPE_E3', $Keeper)
        $card = script:Get-Card $run 'E3_TO_E1'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 371.64d
        $card[0].Confidence | Should -Be 'Medium'
        $card[0].Metadata['AvdKeeperSku'] | Should -Be $Keeper
        @($card[0].Metadata['FlaggedSkus']) | Should -Be @('SPE_E3')
        $card[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $card[0].Text | Should -BeLikeExactly "* NOTE: keep $(Resolve-SkuFriendlyName $Keeper) -- it carries the Azure Virtual Desktop access rights that would leave with Microsoft 365 E3.*"
        $card[0].Text | Should -Match 'Potential annual savings: .371\.64'
    }
    It 'books card 260 at EUR 76.32 beside a Windows license' {
        $card = script:Get-Card (script:Get-RouteRun @('SPB', 'WIN10_VDA_E3')) 'BIZ_PREMIUM_WASTE'
        $card[0].Savings | Should -Be 76.32d
        $card[0].Metadata['AvdKeeperSku'] | Should -Be 'WIN10_VDA_E3'
        $card[0].Text | Should -Match 'NOTE: keep .+ -- it carries the Azure Virtual Desktop access rights that would leave with Microsoft 365 Business Premium\.'
    }
    It 'does not count <Name>' -ForEach @(
        @{ Name = 'an unattended Microsoft 365 E3'; Extra = 'SPE_E3_RPA1'; Off = @{} }
        @{ Name = 'a Teams Rooms Pro license'; Extra = 'Microsoft_Teams_Rooms_Pro'; Off = @{} }
        @{ Name = 'the E5 developer plan'; Extra = 'DEVELOPERPACK_E5'; Off = @{} }
        @{ Name = 'the E5 extra features'; Extra = 'M365_E5_SUITE_COMPONENTS'; Off = @{} }
        @{ Name = 'Office 365 E1'; Extra = 'STANDARDPACK'; Off = @{} }
        @{ Name = 'a part number the catalogue does not know'; Extra = 'TOTALLY_UNKNOWN_SKU_XYZ'; Off = @{} }
        @{ Name = 'a Windows license with its plan switched off'; Extra = 'WIN10_VDA_E3'; Off = @{ WIN10_VDA_E3 = @('Virtualization Rights for Windows 10 (E3/E5+VDA)') } }
        @{ Name = 'a Windows Education license with its plan switched off'; Extra = 'WIN10_ENT_A3_FAC'; Off = @{ WIN10_ENT_A3_FAC = @('Virtualization Rights for Windows 10 (E3/E5+VDA)') } }
    ) {
        $rec = & $script:moveE3
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3', $Extra)) -Tenant (script:New-RouteTenant $Off) -PriorResults @{}
        $rec.Savings | Should -Be 0d
        @($rec.Metadata['AvdRightsBlockedSkus']) | Should -Be @('SPE_E3')
    }
    It 'keeps Windows Education out of the list that card 215 and the Cloud PC checks read: <Sku>' -ForEach @(
        @{ Sku = 'WIN10_ENT_A3_FAC' }, @{ Sku = 'WIN10_ENT_A3_STU' }, @{ Sku = 'WIN10_ENT_A5_FAC' }
    ) {
        Get-WindowsStandaloneSkus | Should -Not -Contain $Sku
        (Get-CpcPrereqSurvivors -SkuList @($Sku) -RemovedSku '' -SkuData $script:sku).Windows | Should -BeFalse
    }
    It 'counts a Windows license with another plan off, and none when the switched-off plans were not read' {
        $rec = & $script:moveE3
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) -Tenant (script:New-RouteTenant @{ WIN10_VDA_E3 = @('UNIVERSAL_PRINT_01') }) -PriorResults @{}
        $rec.Savings | Should -Be 371.64d
        $tenant = script:New-RouteTenant; $tenant.Remove('UserLicenseOffTokensMap')
        $rec = & $script:moveE3
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) -Tenant $tenant -PriorResults @{}
        $rec.Savings | Should -Be 0d
    }
}

Describe 'A license another card takes keeps nothing, whether that card runs before or after' {
    BeforeAll {
        function script:Invoke-Pair([scriptblock]$Other, [int]$OtherPriority) {
            $list = @((script:New-StubScenario 'E3_TO_E1' 255 $script:moveE3), (script:New-StubScenario 'OTHER_CARD' $OtherPriority $Other)) | Sort-Object { $_.Priority }
            $recs = @(Invoke-Scenarios @($list) (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) (script:New-RouteTenant))
            @($recs | Where-Object Tag -eq 'E3_TO_E1')[0]
        }
        $script:takesNamed = { $r = [Recommendation]::new(); $r.Tag = 'OTHER_CARD'; $r.Savings = 83.16d; $r.Tier = 2; $r.Text = 'x'; $r.Metadata['FlaggedSkus'] = [string[]]@('WIN10_VDA_E3'); $r }
        $script:takesUnnamed = { $r = [Recommendation]::new(); $r.Tag = 'OTHER_CARD'; $r.Savings = 83.16d; $r.Tier = 2; $r.Text = 'x'; $r }
        $script:takesNothing = { $r = [Recommendation]::new(); $r.Tag = 'OTHER_CARD'; $r.Savings = [decimal]0; $r.Tier = 2; $r.Text = 'x'; $r.Metadata['FlaggedSkus'] = [string[]]@('WIN10_VDA_E3'); $r }
        $script:takesElse = { $r = [Recommendation]::new(); $r.Tag = 'OTHER_CARD'; $r.Savings = [decimal]10; $r.Tier = 2; $r.Text = 'x'; $r.Metadata['FlaggedSkus'] = [string[]]@('VISIOCLIENT'); $r }
        $script:neutral = { $r = [Recommendation]::new(); $r.Tag = 'VISIO_SEEDED'; $r.Savings = [decimal]10; $r.Tier = 2; $r.Text = 'x'; $r }
    }
    It 'holds the move where a card that runs <When> takes the only license that keeps the rights (<Kind>)' -ForEach @(
        @{ When = 'before'; Priority = 215; Kind = 'named'; Other = 'takesNamed' }
        @{ When = 'before'; Priority = 215; Kind = 'not named'; Other = 'takesUnnamed' }
        @{ When = 'after'; Priority = 270; Kind = 'named'; Other = 'takesNamed' }
        @{ When = 'after'; Priority = 270; Kind = 'not named'; Other = 'takesUnnamed' }
    ) {
        $card = script:Invoke-Pair (Get-Variable -Scope Script -Name $Other -ValueOnly) $Priority
        $card.Savings | Should -Be 0d
        $card.Confidence | Should -Be 'Review'
        $card.Tier | Should -Be 2
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $card.Metadata.ContainsKey('AvdKeeperSku') | Should -BeFalse
        $card.Text | Should -Match 'no other license on this account is shown to keep them'
        $card.Text | Should -Match 'would otherwise save about .371\.64/yr'
        $card.Text | Should -Not -Match 'NOTE: keep|Potential annual savings'
    }
    It 'keeps the move booked where the card that runs <When> <Kind>' -ForEach @(
        @{ When = 'before'; Priority = 215; Kind = 'books nothing'; Other = 'takesNothing' }
        @{ When = 'after'; Priority = 270; Kind = 'books nothing'; Other = 'takesNothing' }
        @{ When = 'before'; Priority = 215; Kind = 'takes another license'; Other = 'takesElse' }
        @{ When = 'after'; Priority = 270; Kind = 'takes another license'; Other = 'takesElse' }
    ) {
        $card = script:Invoke-Pair (Get-Variable -Scope Script -Name $Other -ValueOnly) $Priority
        $card.Savings | Should -Be 371.64d
        $card.Metadata['AvdKeeperSku'] | Should -Be 'WIN10_VDA_E3'
        $card.Text | Should -Match 'NOTE: keep '
    }
    It 'decides the hold before the unread Conditional Access scope is named, so the held card still names it once' {
        $script:scopeNote = 'The audit could not confirm whether a group includes this account in Conditional Access.'
        $scoped = { $r = & $script:moveE3; $r.Metadata['CaScopeNote'] = $script:scopeNote; $r }
        $ctx = script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')
        $ctx.CaScopeEvidence = @{ Source = 'Mapped' }
        $list = @((script:New-StubScenario 'E3_TO_E1' 255 $scoped), (script:New-StubScenario 'OTHER_CARD' 270 $script:takesNamed))
        $card = @(Invoke-Scenarios $list $ctx (script:New-RouteTenant) | Where-Object Tag -eq 'E3_TO_E1')[0]
        $card.Savings | Should -Be 0d
        $card.Confidence | Should -Be 'Review'
        $card.Text | Should -Match 'no other license on this account is shown to keep them'
        [regex]::Matches($card.Text, [regex]::Escape($script:scopeNote)).Count | Should -Be 1
        # The control: with the license left in place the move books, at Review, and names both.
        $kept = @(Invoke-Scenarios @($list[0]) $ctx (script:New-RouteTenant) | Where-Object Tag -eq 'E3_TO_E1')[0]
        $kept.Savings | Should -Be 371.64d
        $kept.Confidence | Should -Be 'Review'
        $kept.Text | Should -Match 'NOTE: keep '
        $kept.Text | Should -BeLikeExactly "* $script:scopeNote"
    }
    It 'keeps the move booked beside a later card of the tags that take no Windows license' {
        $list = @((script:New-StubScenario 'E3_TO_E1' 255 $script:moveE3), (script:New-StubScenario 'VISIO_SEEDED' 270 $script:neutral))
        $recs = @(Invoke-Scenarios $list (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) (script:New-RouteTenant))
        @($recs | Where-Object Tag -eq 'E3_TO_E1')[0].Savings | Should -Be 371.64d
    }
    It 'keeps the move booked where a second license still keeps the rights after the later card' {
        $list = @((script:New-StubScenario 'E3_TO_E1' 255 $script:moveE3), (script:New-StubScenario 'OTHER_CARD' 270 $script:takesNamed))
        $recs = @(Invoke-Scenarios $list (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3', 'WIN_ENT_E5')) (script:New-RouteTenant))
        $card = @($recs | Where-Object Tag -eq 'E3_TO_E1')[0]
        $card.Savings | Should -Be 371.64d
        # The later card takes the Windows license named first, so the card names the one that stays, once.
        $card.Metadata['AvdKeeperSku'] | Should -Be 'WIN_ENT_E5'
        [regex]::Matches($card.Text, 'NOTE: keep ').Count | Should -Be 1
        $card.Text | Should -BeLikeExactly "*NOTE: keep $(Resolve-SkuFriendlyName 'WIN_ENT_E5') -- it carries*"
        (Resolve-SkuFriendlyName 'WIN_ENT_E5') | Should -Not -BeExactly (Resolve-SkuFriendlyName 'WIN10_VDA_E3') -Because 'non-vacuity'
    }
    It 'books one of two moves that would each rely on the other license, the same way on every run' {
        foreach ($pass in 1..2) {
            $run = script:Get-RouteRun @('SPE_E3', 'SPB')
            (script:Get-Card $run 'E3_TO_E1')[0].Savings | Should -Be 371.64d
            (script:Get-Card $run 'E3_TO_E1')[0].Metadata['AvdKeeperSku'] | Should -Be 'SPB'
            $second = script:Get-Card $run 'BIZ_PREMIUM_WASTE'
            $second.Count | Should -Be 1
            $second[0].Savings | Should -Be 0d
            @($second[0].Metadata['AvdRightsBlockedSkus']) | Should -Be @('SPB')
        }
    }
}

Describe 'A card another question already holds is not asked, and a kept license overrides no other hold' {
    It 'leaves a card at EUR 0 as it is' {
        $rec = & $script:moveE3; $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Text = 'Held for another reason.'; $rec.Metadata.Remove('FlaggedSkus'); $rec.Metadata['RemediationIneligible'] = $true
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3')) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Text | Should -Be 'Held for another reason.'
        $rec.Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeFalse
    }
    It 'leaves a card at EUR 0 as it is where it still names its license and the tenant was not read' {
        $rec = & $script:moveE3; $rec.Savings = [decimal]0; $rec.Confidence = 'Review'; $rec.Text = 'Held for another reason.'
        @($rec.Metadata['FlaggedSkus']) | Should -Contain 'SPE_E3' -Because 'non-vacuity: the card names the license that carries the rights'
        $tenant = script:New-RouteTenant; $tenant['AvdEvidence'] = @{ Loaded = $false; FailureReason = 'NotRun' }
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3')) -Tenant $tenant -PriorResults @{}
        $rec.Text | Should -Be 'Held for another reason.'
        $rec.Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeFalse
    }
    It 'keeps card 255 held over a Cloud PC although a Windows license stays' {
        $run = script:Get-RouteRun @('SPE_E3', 'CPC_E_2C_8GB_128GB', 'WIN10_VDA_E3') -Set { param($c) $c.HasCpcEnterprise = $true }
        @($run.Recs | Where-Object { $_.Tag -eq 'E3_TO_E1' -and $_.Savings -gt 0 }).Count | Should -Be 0
    }
}

Describe 'The right-sizing view offers no lower plan where the rights are not shown to stay' {
    BeforeAll {
        function script:Get-RouteModel([string[]]$Skus, [switch]$NoCard, [string]$Booked) {
            $row = (script:Get-RouteRun $Skus).Csv
            if ($NoCard) { $row.Assessment = ''; $row.'All Tags' = ''; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = '' }
            if ($Booked) { $row.'Savings Breakdown' = $Booked }
            Build-TargetLicenseModel -UserRow $row -SkuData $script:sku
        }
    }
    It 'offers <Sku> no plan without the rights, also from an export without the card' -ForEach @(@{ Sku = 'SPE_E3' }, @{ Sku = 'SPB' }) {
        foreach ($model in (script:Get-RouteModel @($Sku)), (script:Get-RouteModel @($Sku) -NoCard)) {
            Test-LoaSkuCarriesAvdRight -Sku $model.TargetBaseSku -SkuData $script:sku | Should -BeTrue
        }
    }
    It 'withholds <Tier> from <Sku> with the reason, and not Microsoft 365 F3' -ForEach @(
        @{ Sku = 'SPE_E3'; Current = 'E3'; Tier = 'E1' }, @{ Sku = 'SPE_E3'; Current = 'E3'; Tier = 'F1' }, @{ Sku = 'SPE_E3'; Current = 'E3'; Tier = 'ExoOnly' }
        @{ Sku = 'SPB'; Current = 'BusinessPremium'; Tier = 'BusinessStandard' }, @{ Sku = 'SPB'; Current = 'BusinessPremium'; Tier = 'BusinessBasic' }
        @{ Sku = 'SPE_E5'; Current = 'E5'; Tier = 'E1' }
    ) {
        $row = (script:Get-RouteRun @($Sku)).Csv
        $row.Assessment = ''; $row.'All Tags' = ''; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = ''
        $ask = { param($r, $tier, $skus) InModuleScope TargetLicense -Parameters @{ r = $r; tier = $tier; cur = $Current; base = $Sku; sd = $script:sku } {
            Get-TargetLicenseBlockers -UserRow $r -CandidateTier $tier -CurrentTier $cur -Family 'Enterprise' -CurrentBaseSku $base -SkuData $sd } }
        $held = & $ask $row $Tier
        $held.Blocked | Should -BeTrue
        @($held.Codes) | Should -Contain 'AVD_RIGHTS'
        $held.Reason | Should -Match 'the current base includes Azure Virtual Desktop access rights that the lower plan does not, and this view cannot confirm that another license keeps them'
        @((& $ask $row 'F3').Codes) | Should -Not -Contain 'AVD_RIGHTS'
        # Beside a Windows license the same step is offered, unless another card books on the row.
        $kept = (script:Get-RouteRun @($Sku, 'WIN10_VDA_E3')).Csv
        $kept.Assessment = ''; $kept.'All Tags' = ''; $kept.'Remediation Ineligible Tags' = ''; $kept.'Savings Breakdown' = ''
        @((& $ask $kept $Tier).Codes) | Should -Not -Contain 'AVD_RIGHTS'
        $kept.'Savings Breakdown' = 'ANY_OTHER_CARD=10.00'
        @((& $ask $kept $Tier).Codes) | Should -Contain 'AVD_RIGHTS'
        # A booked card of the list answers only where its text names a license that keeps the rights of this base.
        $kept.'Savings Breakdown' = 'E3_TO_E1=371.64'
        @((& $ask $kept $Tier).Codes) | Should -Contain 'AVD_RIGHTS'
        $kept.Assessment = "NOTE: keep a Windows license -- $(Get-LoaAvdKeptClause -Sku $Sku)"
        @((& $ask $kept $Tier).Codes) | Should -Not -Contain 'AVD_RIGHTS'
        $kept.Assessment = "NOTE: keep a Windows license -- $(Get-LoaAvdKeptClause -Sku 'SPE_F1')"
        @((& $ask $kept $Tier).Codes) | Should -Contain 'AVD_RIGHTS' -Because 'the card speaks of another license'
        $kept.Assessment = "NOTE: keep a Windows license -- $(Get-LoaAvdKeptClause -Sku $Sku)"
        $kept.'Savings Breakdown' = 'E3_TO_E1=0.00'
        @((& $ask $kept $Tier).Codes) | Should -Contain 'AVD_RIGHTS'
    }
    It 'is not answered by a booked move that keeps the rights: Microsoft 365 E3 to F3, then <Tier>' -ForEach @(@{ Tier = 'F1' }, @{ Tier = 'E1' }, @{ Tier = 'ExoOnly' }) {
        $row = (script:Get-RouteRun @('SPE_E3')).Csv
        $row.Assessment = 'A move to Microsoft 365 F3.'; $row.'All Tags' = 'FRONTLINE'; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = 'FRONTLINE=366.96'
        $got = InModuleScope TargetLicense -Parameters @{ r = $row; tier = $Tier; sd = $script:sku } { Get-TargetLicenseBlockers -UserRow $r -CandidateTier $tier -CurrentTier 'E3' -Family 'Enterprise' -CurrentBaseSku 'SPE_E3' -SkuData $sd }
        @($got.Codes) | Should -Contain 'AVD_RIGHTS'
    }
    It 'does not offer away the Microsoft 365 F3 that a Business Premium card says to keep' {
        $run = script:Get-RouteRun @('SPE_F1', 'SPB')
        $card = script:Get-Card $run 'BIZ_PREMIUM_WASTE'
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Metadata['AvdKeeperSku'] | Should -Be 'SPE_F1'
        $got = InModuleScope TargetLicense -Parameters @{ r = $run.Csv; sd = $script:sku } { Get-TargetLicenseBlockers -UserRow $r -CandidateTier 'F1' -CurrentTier 'F3' -Family 'Enterprise' -CurrentBaseSku 'SPE_F1' -SkuData $sd }
        @($got.Codes) | Should -Contain 'AVD_RIGHTS'
    }
    It 'follows the card where it booked the move' {
        $model = script:Get-RouteModel @('SPE_E3', 'WIN10_VDA_E3')
        @($model.BlockCodes) | Should -Not -Contain 'AVD_RIGHTS'
    }
    It 'leaves Office 365 E3 as it was' {
        @((script:Get-RouteModel @('ENTERPRISEPACK')).BlockCodes) | Should -Not -Contain 'AVD_RIGHTS'
        @((script:Get-RouteModel @('ENTERPRISEPACK') -NoCard).BlockCodes) | Should -Not -Contain 'AVD_RIGHTS'
    }
}

Describe 'The tenant answers first: no hold where Azure Virtual Desktop is not set up or shows no use' {
    BeforeAll {
        function script:New-AvdTenant([hashtable]$Evidence) { $t = script:New-RouteTenant; if ($null -ne $Evidence) { $t['AvdEvidence'] = $Evidence }; $t }
        $script:evNotSetUp = @{ Family = 'AvdEvidence'; Loaded = $true; AppPresent = $false; SignInsRead = $false; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0; CloudPcUserSignIns = 0; FailureReason = '' }
        $script:evNoUse    = @{ Family = 'AvdEvidence'; Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = 0; CloudPcUserSignIns = 4; FailureReason = '' }
        $script:evInUse    = @{ Family = 'AvdEvidence'; Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 1; CloudPcUserSignIns = 0; FailureReason = '' }
    }

    It 'reads the state <Want> from <Name>' -ForEach @(
        @{ Name = 'no key';                         Want = 'Unknown';  Ev = $null }
        @{ Name = 'a collector that did not run';   Want = 'Unknown';  Ev = @{ Family = 'AvdEvidence'; Loaded = $false; FailureReason = 'NotRun' } }
        @{ Name = 'a failed directory read';        Want = 'Unknown';  Ev = @{ Loaded = $false; AppPresent = $null; FailureReason = 'DirectoryReadFailed' } }
        @{ Name = 'a text flag in place of a bool'; Want = 'Unknown';  Ev = @{ Loaded = 'True'; AppPresent = 'False' } }
        @{ Name = 'an app flag that is not a bool'; Want = 'Unknown';  Ev = @{ Loaded = $true; AppPresent = $null } }
        @{ Name = 'a failed read that still says no app'; Want = 'Unknown'; Ev = @{ Loaded = $false; AppPresent = $false; FailureReason = 'DirectoryReadFailed' } }
        @{ Name = 'an unread log that claims to be complete'; Want = 'Unknown'; Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $false; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = 0 } }
        @{ Name = 'no app in the directory';        Want = 'NotSetUp'; Ev = @{ Loaded = $true; AppPresent = $false } }
        @{ Name = 'a failed sign-in read';          Want = 'Unknown';  Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $false; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0 } }
        @{ Name = 'a cut-off sign-in read';         Want = 'Unknown';  Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0 } }
        @{ Name = 'a count that is text';           Want = 'Unknown';  Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = '0' } }
        @{ Name = 'no window';                      Want = 'Unknown';  Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 0; OtherUserSignIns = 0 } }
        @{ Name = 'a complete read without use';    Want = 'NoUse';    Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = 0 } }
        @{ Name = 'one other account, read cut off'; Want = 'InUse';   Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 1 } }
    ) {
        $t = @{}; if ($null -ne $Ev) { $t['AvdEvidence'] = $Ev }
        (Get-LoaAvdTenantState -Tenant $t).State | Should -BeExactly $Want
    }
    It 'reads a missing tenant as Unknown' { (Get-LoaAvdTenantState -Tenant $null).State | Should -BeExactly 'Unknown' }

    It 'books 255 in full where the directory holds no app, and leaves the card''s text as it was' {
        $run = script:Get-RouteRun @('SPE_E3') (script:New-AvdTenant $script:evNotSetUp)
        $rec = script:Get-Card $run 'E3_TO_E1'
        $rec.Count | Should -Be 1
        $rec[0].Savings | Should -BeOfType ([decimal])
        $rec[0].Savings | Should -Be 371.64d
        $rec[0].Confidence | Should -Not -Be 'Review'
        $rec[0].Metadata['AvdTenantState'] | Should -BeExactly 'NotSetUp'
        $rec[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $rec[0].Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeFalse
        $rec[0].Metadata.ContainsKey('AvdKeeperSku') | Should -BeFalse
        @($rec[0].Metadata['FlaggedSkus']) | Should -Contain 'SPE_E3'
        $rec[0].Text | Should -Not -Match 'Azure Virtual Desktop' -Because 'owner, 2026-12-20: no sentence about a service the tenant does not have'
        $held = script:Get-Card (script:Get-RouteRun @('SPE_E3')) 'E3_TO_E1'
        $held[0].Text | Should -Match 'Azure Virtual Desktop' -Because 'control: the same seat on an unread tenant names it'
        $rec[0].Text | Should -Not -Match 'The audit cannot see Azure Virtual Desktop use'
        $run.Csv.'Savings Breakdown' | Should -Match 'E3_TO_E1=371\.64'
    }
    It 'books 260 in full where the sign-in log was read to its end without use, and names the window' {
        $run = script:Get-RouteRun @('SPB') (script:New-AvdTenant $script:evNoUse)
        $rec = script:Get-Card $run 'BIZ_PREMIUM_WASTE'
        $rec.Count | Should -Be 1
        $rec[0].Savings | Should -Be 76.32d
        $rec[0].Metadata['AvdTenantState'] | Should -BeExactly 'NoUse'
        $rec[0].Text | Should -BeLikeExactly '*-- the sign-in log shows no successful sign-in to Azure Virtual Desktop in the last 30 days by an account without a Cloud PC.*'
    }
    It 'holds 255 where another account signed in, and says so' {
        $run = script:Get-RouteRun @('SPE_E3') (script:New-AvdTenant $script:evInUse)
        $rec = script:Get-Card $run 'E3_TO_E1'
        $rec.Count | Should -Be 1
        $rec[0].Savings | Should -Be 0d
        $rec[0].Confidence | Should -Be 'Review'
        $rec[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $rec[0].Metadata.ContainsKey('AvdTenantState') | Should -BeFalse
        $rec[0].Text | Should -BeLikeExactly '*Sign-ins to Azure Virtual Desktop were recorded in this tenant in the last 30 days. The audit cannot see Azure Virtual Desktop use per account, so confirm that the user does not use it or holds another eligible license before any change.*'
    }
    It 'holds 255 as before where the reading is <Name>' -ForEach @(
        @{ Name = 'absent';   Ev = $null }
        @{ Name = 'not run';  Ev = @{ Family = 'AvdEvidence'; Loaded = $false; FailureReason = 'NotRun' } }
        @{ Name = 'cut off';  Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0 } }
    ) {
        $run = script:Get-RouteRun @('SPE_E3') (script:New-AvdTenant $Ev)
        script:Assert-RouteHeld (script:Get-Card $run 'E3_TO_E1')[0] 'Microsoft 365 E3' 'Office 365 E1' '371.64'
        (script:Get-Card $run 'E3_TO_E1')[0].Text | Should -Not -Match 'Sign-ins to Azure Virtual Desktop were recorded'
    }
    It 'still names the license to keep where the tenant is in use and one stays' {
        $run = script:Get-RouteRun @('SPE_E3', 'WIN10_VDA_E3') (script:New-AvdTenant $script:evInUse)
        $rec = (script:Get-Card $run 'E3_TO_E1')[0]
        $rec.Savings | Should -Be 371.64d
        $rec.Metadata['AvdKeeperSku'] | Should -BeExactly 'WIN10_VDA_E3'
    }
    It 'leaves a card off a suite without the rights alone in every state' {
        foreach ($ev in $script:evNotSetUp, $script:evNoUse, $script:evInUse) {
            $rec = (script:Get-Card (script:Get-RouteRun @('ENTERPRISEPACK') (script:New-AvdTenant $ev)) 'E3_TO_E1')[0]
            $rec.Savings | Should -Be 226.56d
            $rec.Text | Should -Not -Match 'Azure Virtual Desktop'
        }
    }
    It 'finds the Cloud PC holders in the license map' {
        $map = [ordered]@{ 'a@test.invalid' = 'SPE_E3; CPC_E_2C_8GB_128GB'; 'b@test.invalid' = 'SPE_E3'; 'c@test.invalid' = 'Windows_365_S_2vCPU_4GB_64GB'; 'd@test.invalid' = '[UNLICENSED]' }
        $got = Get-LoaCloudPcHolderUpns -UserLicenseMap $map
        , $got | Should -BeOfType ([string[]])
        @($got | Sort-Object) | Should -Be @('a@test.invalid', 'c@test.invalid')
        $none = Get-LoaCloudPcHolderUpns -UserLicenseMap $null
        $none.Count | Should -Be 0
    }
}

Describe 'Cards 050 and 130 name their target in their own stamp and are asked the same question' {
    BeforeAll {
        function script:New-AvdTenant2([hashtable]$Evidence) { $t = script:New-RouteTenant; if ($null -ne $Evidence) { $t['AvdEvidence'] = $Evidence }; $t }
        $script:noAvd = @{ Family = 'AvdEvidence'; Loaded = $true; AppPresent = $false; SignInsRead = $false; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0; CloudPcUserSignIns = 0; FailureReason = '' }
        # An account that signed in three days ago and shows no workload activity: card 050 proposes Office 365 E1.
        $script:idle = {
            param($c)
            $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
            $c.EmailSend = 0; $c.EmailReceive = 0; $c.EmailRead = 0; $c.TeamsChatMsg = 0; $c.HasAnyActivity = $false
        }
        # A mailbox read over POP3 only: card 130 proposes one Exchange Online plan in place of every license.
        $script:legacy = {
            param($c)
            $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }; $c.EmailClientsStr = 'POP3'; $c.EmailIntensity = 'Low'
            $c.TeamsChatMsg = 0; $c.HasTeamsEntitlement = $false; $c.EmailTotal = 70
        }
    }

    It 'holds the move of an idle account to Office 365 E1, keeps the exact-zero stamp and files no package' {
        $booked = script:Get-Card (script:Get-RouteRun @('SPE_E3') (script:New-AvdTenant2 $script:noAvd) $script:idle) 'NO_ACTIVITY'
        $booked.Count | Should -Be 1
        $booked[0].Savings | Should -BeGreaterThan 0
        $booked[0].Tier | Should -Be 1
        $booked[0].Metadata['RightSizeTargetSku'] | Should -Be 'STANDARDPACK'
        $booked[0].Metadata['NoActRightsizeSave'] | Should -Be $booked[0].Savings
        $booked[0].Metadata['AvdTenantState'] | Should -Be 'NotSetUp'
        $booked[0].Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeFalse
        $amount = ([decimal]$booked[0].Savings).ToString('N2', [cultureinfo]::InvariantCulture)

        $run = script:Get-RouteRun @('SPE_E3') (script:New-RouteTenant) $script:idle
        $card = script:Get-Card $run 'NO_ACTIVITY'
        $card.Count | Should -Be 1
        script:Assert-RouteHeld $card[0] 'Microsoft 365 E3' 'Office 365 E1' $amount
        $card[0].Text | Should -BeLikeExactly 'No M365 workload activity detected, but the account signed in recently (last Entra sign-in 3 days ago). Microsoft 365 E3 includes *'
        @($card[0].Metadata['AvdRightsBlockedSkus']) | Should -Be @('SPE_E3')
        $card[0].Metadata.ContainsKey('NoActRightsizeSave') | Should -BeTrue
        $card[0].Metadata['NoActRightsizeSave'] | Should -BeOfType ([decimal])
        $card[0].Metadata['NoActRightsizeSave'] | Should -Be 0d
        $card[0].Metadata.ContainsKey('RightSizeTargetSku') | Should -BeFalse
        "$($run.Csv.'Estimated Annual Savings (EUR)')" | Should -BeIn @('0', '0.00')
        "$($run.Csv.'Remediation Ineligible Tags')" | Should -Match 'NO_ACTIVITY'
        @($run.Packages | Where-Object { $_.Tags -contains 'NO_ACTIVITY' }).Count | Should -Be 0
    }

    It 'holds the replacement of every license by an Exchange Online plan, and releases what it claimed' {
        $booked = script:Get-Card (script:Get-RouteRun @('SPE_E3') (script:New-AvdTenant2 $script:noAvd) $script:legacy) 'LEGACY_SERVICE'
        $booked.Count | Should -Be 1
        $booked[0].Savings | Should -BeGreaterThan 0
        @($booked[0].Metadata['WholeStackRemovedSkus']) | Should -Be @('SPE_E3')
        $booked[0].Metadata['AvdTenantState'] | Should -Be 'NotSetUp'
        $amount = ([decimal]$booked[0].Savings).ToString('N2', [cultureinfo]::InvariantCulture)

        $run = script:Get-RouteRun @('SPE_E3') (script:New-RouteTenant) $script:legacy
        $card = script:Get-Card $run 'LEGACY_SERVICE'
        $card.Count | Should -Be 1
        script:Assert-RouteHeld $card[0] 'Microsoft 365 E3' 'Exchange Online (Plan 1)' $amount
        $card[0].Text | Should -BeLikeExactly 'Email activity via legacy protocols only (POP3) -- no Outlook Desktop, OWA, or Mobile used. Microsoft 365 E3 includes *'
        $card[0].Metadata.ContainsKey('WholeStackRemovedSkus') | Should -BeFalse
        $card[0].Metadata.ContainsKey('ExchangeTargetSkus') | Should -BeFalse
        Test-LegacyServiceReplacementBooked @{ LEGACY_SERVICE = @($card[0]) } | Should -BeFalse
        "$($run.Csv.'Remediation Ineligible Tags')" | Should -Match 'LEGACY_SERVICE'
        @($run.Packages | Where-Object { $_.Tags -contains 'LEGACY_SERVICE' }).Count | Should -Be 0
        ConvertTo-StableDecimal $run.Row.'Estimated Annual Savings (EUR)' | Should -Be 0d
        # No other card books the same move in its place.
        @($run.Recs | Where-Object { $_.Savings -gt 0 -and $_.Tag -in 'E3_TO_E1', 'EXO_ONLY_DOWNGRADE', 'FRONTLINE', 'NO_ACTIVITY' }).Count | Should -Be 0
    }

    It 'counts no other license as keeping the rights where card 130 takes them all' {
        $rec = [Recommendation]::new(); $rec.Tag = 'LEGACY_SERVICE'; $rec.Savings = 300d; $rec.Tier = 2; $rec.Confidence = 'Medium'; $rec.Text = 'Legacy protocols only. Note: verify the client.'
        $rec.Metadata['WholeStackRemovedSkus'] = [string[]]@('SPE_E3', 'WIN10_VDA_E3'); $rec.Metadata['ExchangeTargetSkus'] = [string[]]@('EXCHANGESTANDARD')
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 0d
        $rec.Metadata.ContainsKey('AvdKeeperSku') | Should -BeFalse
        @($rec.Metadata['AvdRightsBlockedSkus']) | Should -Be @('SPE_E3')
        # The same two licenses on a card that moves one suite: the Windows license keeps the rights and the card books.
        $move = [Recommendation]::new(); $move.Tag = 'E3_TO_E1'; $move.Savings = 300d; $move.Tier = 2; $move.Confidence = 'Medium'; $move.Text = 'A move.'
        $move.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3')
        Set-LoaAvdRightsHold -Rec $move -Ctx (script:New-RouteCtx @('SPE_E3', 'WIN10_VDA_E3')) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $move.Savings | Should -Be 300d
        $move.Metadata['AvdKeeperSku'] | Should -Be 'WIN10_VDA_E3'
    }

    It 'keeps the idle move booked and names the license to keep where a Windows license stays' {
        $rec = [Recommendation]::new(); $rec.Tag = 'NO_ACTIVITY'; $rec.Savings = 300d; $rec.Tier = 1; $rec.Confidence = 'Medium'; $rec.Text = 'No activity. Potential savings: EUR 25.00/mo.'
        $rec.Metadata['NoActRightsizeSave'] = 300d; $rec.Metadata['RightSizeTargetSku'] = 'STANDARDPACK'
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('WIN10_VDA_E3', 'SPE_E3')) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 300d
        $rec.Tier | Should -Be 1
        $rec.Metadata['AvdKeeperSku'] | Should -Be 'WIN10_VDA_E3'
        $rec.Metadata['NoActRightsizeSave'] | Should -Be 300d
        $rec.Text | Should -Match 'NOTE: keep .* -- it carries the Azure Virtual Desktop access rights that would leave with Microsoft 365 E3\. Potential savings'
    }

    It 'leaves <Name> as it is' -ForEach @(
        @{ Name = 'the flat removal of an idle account'; Tag = 'NO_ACTIVITY'; Skus = @('SPE_E3'); Meta = @{ FlaggedSkus = [string[]]@('SPE_E3') } }
        @{ Name = 'an idle move to Microsoft 365 E3 for a Cloud PC'; Tag = 'NO_ACTIVITY'; Skus = @('SPE_E5'); Meta = @{ NoActRightsizeSave = 100d; RightSizeTargetSku = 'SPE_E3' } }
        @{ Name = 'an idle move off Office 365 E3'; Tag = 'NO_ACTIVITY'; Skus = @('ENTERPRISEPACK'); Meta = @{ NoActRightsizeSave = 100d; RightSizeTargetSku = 'STANDARDPACK' } }
        @{ Name = 'an idle card with the stamp and no target'; Tag = 'NO_ACTIVITY'; Skus = @('SPE_E3'); Meta = @{ NoActRightsizeSave = 100d } }
        @{ Name = 'a legacy-protocol card off Office 365 E3'; Tag = 'LEGACY_SERVICE'; Skus = @('ENTERPRISEPACK'); Meta = @{ WholeStackRemovedSkus = [string[]]@('ENTERPRISEPACK'); ExchangeTargetSkus = [string[]]@('EXCHANGESTANDARD') } }
        @{ Name = 'a legacy-protocol card that claims no license'; Tag = 'LEGACY_SERVICE'; Skus = @('SPE_E3'); Meta = @{} }
    ) {
        $rec = [Recommendation]::new(); $rec.Tag = $Tag; $rec.Savings = 100d; $rec.Tier = 1; $rec.Confidence = 'Medium'; $rec.Text = 'A card. Potential savings: EUR 100.00'
        foreach ($k in $Meta.Keys) { $rec.Metadata[$k] = $Meta[$k] }
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx $Skus) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 100d
        $rec.Tier | Should -Be 1
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -BeExactly 'A card. Potential savings: EUR 100.00'
        $rec.Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeFalse
        $rec.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }

    It 'does not let a booked 050 or 130 answer the question for the right-sizing view' {
        $tags = @(Get-LoaAvdMoveCardTags)
        $tags | Should -Contain 'E3_TO_E1'
        $tags | Should -Not -Contain 'NO_ACTIVITY'
        $tags | Should -Not -Contain 'LEGACY_SERVICE'
    }
}

Describe 'The held card keeps what its scenario observed, and the reviewed summary names the question' {
    BeforeAll {
        function script:New-HoldRec([string]$Tag, [string]$Source, [string]$Text) {
            $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Savings = 100d; $r.Tier = 2; $r.Confidence = 'Medium'; $r.Text = $Text
            $r.Metadata['FlaggedSkus'] = [string[]]@($Source); $r
        }
    }
    It 'does not deny the Outlook on the web that the other usage report shows' {
        $run = script:Get-RouteRun @('SPE_E3') (script:New-RouteTenant) {
            param($c)
            $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' }; $c.EmailClientsStr = 'POP3'; $c.EmailIntensity = 'Low'
            $c.TeamsChatMsg = 0; $c.HasTeamsEntitlement = $false; $c.EmailTotal = 70; $c.WebApps = @('Outlook')
        }
        $card = script:Get-Card $run 'LEGACY_SERVICE'
        $card.Count | Should -Be 1
        $card[0].Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeTrue
        $card[0].Text | Should -BeLikeExactly '*though the Microsoft 365 Apps usage report shows Outlook on the web. Microsoft 365 E3 includes access rights*'
    }
    It 'says what card 260 measured and claims nothing about the security features' {
        $card = script:Get-Card (script:Get-RouteRun @('SPB')) 'BIZ_PREMIUM_WASTE'
        $card[0].Text | Should -BeLikeExactly 'No managed devices were found. Microsoft 365 Business Premium includes access rights*'
        $card[0].Text | Should -Not -Match 'No use of'
    }
    It 'keeps the question of the <Name> gate' -ForEach @(
        @{ Name = 'telephone'; Open = 'Verify the telephone service before this change.' }
        @{ Name = 'Exchange DLP'; Open = 'Verify the remaining Exchange DLP licence before this change.' }
    ) {
        $rec = script:New-HoldRec 'E3_TO_E1' 'SPE_E3' "Holds Microsoft 365 E3 (39.67/mo) but shows no desktop Office use. $Open Potential annual savings: 100.00"
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @('SPE_E3')) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 0d
        $rec.Text | Should -BeLikeExactly "Holds Microsoft 365 E3 (39.67/mo) but shows no desktop Office use. Microsoft 365 E3 includes*while that question is open. $Open"
    }
    It 'names the edition without Teams that the amount was priced for: <Tag>' -ForEach @(
        @{ Tag = 'E3_TO_E1'; Source = 'Microsoft_365_E3_(no_Teams)'; Target = 'Office_365_E1_(no_Teams)'; Not = 'STANDARDPACK' }
        @{ Tag = 'BIZ_PREMIUM_WASTE'; Source = 'Microsoft_365_Business_Premium_(no_Teams)'; Target = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'; Not = 'O365_BUSINESS_PREMIUM' }
    ) {
        $rec = script:New-HoldRec $Tag $Source 'A move. Potential annual savings: 100.00'
        Set-LoaAvdRightsHold -Rec $rec -Ctx (script:New-RouteCtx @($Source)) -Tenant (script:New-RouteTenant) -PriorResults @{}
        $rec.Savings | Should -Be 0d
        $rec.Text | Should -BeLikeExactly "*; $(Resolve-SkuFriendlyName $Target) does not, and*The change to $(Resolve-SkuFriendlyName $Target) would otherwise*"
        (Resolve-SkuFriendlyName $Target) | Should -Not -BeExactly (Resolve-SkuFriendlyName $Not) -Because 'non-vacuity'
    }
    It 'tells the reader of the reviewed summary to <Name>' -ForEach @(
        @{ Name = 'confirm the use of a held card'; Skus = @('SPE_E3'); Want = 'Defer .*Confirm that the user does not need Azure Virtual Desktop, or that another license covers it\.' }
        @{ Name = 'keep the license a booked card relies on'; Skus = @('SPE_E3', 'WIN10_VDA_E3'); Want = 'Keep Windows 10/11 Enterprise E3, which covers Azure Virtual Desktop access\.' }
    ) {
        Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -DisableNameChecking
        $tenant = script:New-RouteTenant; $tenant['IncludeAssessmentText'] = $true
        $ctx = script:New-RouteCtx $Skus
        $card = @(Invoke-Scenarios $script:all $ctx $tenant | Where-Object Tag -eq 'E3_TO_E1')
        $card.Count | Should -Be 1
        $row = [pscustomobject]@{ Assessment = $card[0].Text; 'All Tags' = 'E3_TO_E1'; 'Estimated Annual Savings (EUR)' = $card[0].Savings; 'Estimated Compliance Cost (EUR)' = 0 }
        $shown = New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations $card -ReportPeriod D90
        $shown.Summary | Should -Match $Want
        $shown.Details | Should -Match 'Azure Virtual Desktop'
    }
}

Describe 'The collector reads the directory first and the sign-in log only where the app exists' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\SignInLogCollection.psm1" -Force -DisableNameChecking
        # Every answer comes from this table: a request the test did not plan fails it.
        $global:LoaAvdTestCalls = [System.Collections.Generic.List[string]]::new()
        $global:LoaAvdTestAnswer = { param($Uri) throw "unplanned request: $Uri" }
        function script:Invoke-AvdCollector([scriptblock]$Answer, [string[]]$CloudPc = @(), [int]$MaxPages = 10) {
            $global:LoaAvdTestCalls.Clear(); $global:LoaAvdTestAnswer = $Answer
            Get-AvdTenantEvidence -CloudPcUpns $CloudPc -MinRequestIntervalMs 0 -MaxPagesPerKind $MaxPages -Now ([datetime]::new(2026, 12, 20, 0, 0, 0, [DateTimeKind]::Utc)) 6>$null 3>$null
        }
        function script:New-Rows([string[]]$Upns) { , @($Upns | ForEach-Object { @{ userPrincipalName = $_; userId = [guid]::NewGuid().ToString() } }) }
    }
    BeforeEach {
        Mock -ModuleName SignInLogCollection Write-Log {}
        Mock -ModuleName SignInLogCollection Invoke-GraphWithRetry { $global:LoaAvdTestCalls.Add([uri]::UnescapeDataString($Uri)); & $global:LoaAvdTestAnswer ([uri]::UnescapeDataString($Uri)) }
    }
    AfterAll { Remove-Variable -Name LoaAvdTestCalls, LoaAvdTestAnswer -Scope Global -ErrorAction SilentlyContinue }

    It 'answers "not set up" from the directory alone and never reads the sign-in log' {
        $ev = script:Invoke-AvdCollector { param($u) if ($u -match '/servicePrincipals\?') { @{ value = @() } } else { throw "unplanned: $u" } }
        $ev.Loaded | Should -BeTrue; $ev.AppPresent | Should -BeOfType ([bool]); $ev.AppPresent | Should -BeFalse
        $ev.SignInsRead | Should -BeFalse
        $global:LoaAvdTestCalls.Count | Should -Be 1
        $global:LoaAvdTestCalls[0] | Should -BeLikeExactly "https://graph.microsoft.com/v1.0/servicePrincipals?`$filter=appId eq '9cdead84-a844-4324-93f2-b2e6bb768d07'*"
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'NotSetUp'
    }
    It 'reads successful sign-ins to the app as the resource, both kinds, over 30 days' {
        $ev = script:Invoke-AvdCollector { param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { @{ value = @() } } }
        $global:LoaAvdTestCalls.Count | Should -Be 3
        $global:LoaAvdTestCalls[1] | Should -BeLikeExactly "https://graph.microsoft.com/beta/auditLogs/signIns?`$filter=resourceId eq '9cdead84-a844-4324-93f2-b2e6bb768d07' and status/errorCode eq 0 and createdDateTime ge 2026-11-20T00:00:00Z and signInEventTypes/any(t: t eq 'interactiveUser')&`$select=userPrincipalName,userId&`$top=999"
        $global:LoaAvdTestCalls[2] | Should -BeLikeExactly "*signInEventTypes/any(t: t eq 'nonInteractiveUser')*"
        $ev.SignInsRead | Should -BeTrue; $ev.SignInsComplete | Should -BeTrue
        $ev.OtherUserSignIns | Should -BeOfType ([int]); $ev.OtherUserSignIns | Should -Be 0
        $ev.WindowDays | Should -Be 30
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'NoUse'
    }
    It 'sets a Cloud PC holder aside, whatever the case of the name, and counts the holders seen' {
        $ev = script:Invoke-AvdCollector -CloudPc 'Pc1@test.invalid', 'pc2@test.invalid' {
            param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } elseif ($u -match "'interactiveUser'") { @{ value = (script:New-Rows 'pc1@test.invalid', 'pc1@test.invalid') } } else { @{ value = (script:New-Rows 'PC2@test.invalid') } } }
        $ev.OtherUserSignIns | Should -Be 0; $ev.CloudPcUserSignIns | Should -Be 2; $ev.SignInsComplete | Should -BeTrue
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'NoUse'
    }
    It 'stops at the first account without a Cloud PC: in use' {
        $ev = script:Invoke-AvdCollector -CloudPc 'pc1@test.invalid' {
            param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { @{ value = (script:New-Rows 'pc1@test.invalid', 'worker@test.invalid'); '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' } } }
        $ev.OtherUserSignIns | Should -Be 1
        $global:LoaAvdTestCalls.Count | Should -Be 2
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'InUse'
    }
    It 'finds use on a later page and in the second kind' {
        $ev = script:Invoke-AvdCollector -CloudPc 'pc1@test.invalid' {
            param($u)
            if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } }
            elseif ($u -match "'interactiveUser'") { @{ value = (script:New-Rows 'pc1@test.invalid'); '@odata.nextLink' = 'https://graph.microsoft.com/beta/page2' } }
            elseif ($u -match 'page2') { @{ value = (script:New-Rows 'pc1@test.invalid') } }
            else { @{ value = (script:New-Rows 'worker@test.invalid') } } }
        $global:LoaAvdTestCalls.Count | Should -Be 4
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'InUse'
    }
    It 'counts a row without a name as another account' {
        $ev = script:Invoke-AvdCollector { param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { @{ value = @(@{ userPrincipalName = ''; userId = 'y' }) } } }
        $ev.OtherUserSignIns | Should -Be 1
    }
    It 'leaves the answer unknown where the page limit cuts the read off' {
        $ev = script:Invoke-AvdCollector -CloudPc 'pc1@test.invalid' -MaxPages 2 {
            param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { @{ value = (script:New-Rows 'pc1@test.invalid'); '@odata.nextLink' = 'https://graph.microsoft.com/beta/more' } } }
        $ev.SignInsRead | Should -BeTrue; $ev.SignInsComplete | Should -BeFalse; $ev.FailureReason | Should -BeExactly 'PageLimitReached'
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'Unknown'
    }
    It 'leaves the answer unknown where the <Name> fails, and does not throw' -ForEach @(
        @{ Name = 'directory read'; Reason = 'DirectoryReadFailed'; Answer = { param($u) throw 'Forbidden' } }
        @{ Name = 'directory answer'; Reason = 'DirectoryReadFailed'; Answer = { param($u) $null } }
        @{ Name = 'sign-in read'; Reason = 'SignInReadFailed'; Answer = { param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { throw 'Tenant has no premium license' } } }
        @{ Name = 'sign-in answer'; Reason = 'SignInReadFailed'; Answer = { param($u) if ($u -match '/servicePrincipals\?') { @{ value = @(@{ id = 'x' }) } } else { @{ } } } }
    ) {
        $warnings = [System.Collections.Generic.List[string]]::new()
        $global:LoaAvdTestCalls.Clear(); $global:LoaAvdTestAnswer = $Answer
        $ev = Get-AvdTenantEvidence -MinRequestIntervalMs 0 -SkippedWarnings $warnings 6>$null 3>$null
        $ev.FailureReason | Should -BeExactly $Reason
        (Get-LoaAvdTenantState -Tenant @{ AvdEvidence = $ev }).State | Should -BeExactly 'Unknown'
    }
    It 'is called by the orchestrator, and its result reaches the tenant table' {
        $src = Get-Content -Raw "$PSScriptRoot\..\Invoke-M365LOA.ps1"
        $errors = $null; $ast = [System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$errors)
        $errors.Count | Should -Be 0
        @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-AvdTenantEvidence' }, $true)).Count | Should -Be 1
        @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) | ForEach-Object { $_.KeyValuePairs } | Where-Object { "$($_.Item1)" -eq 'AvdEvidence' }).Count | Should -Be 1
    }
}

Describe 'Column 127 carries the tenant answer to the right-sizing view' {
    It 'writes <Label> for a tenant in state <State> and reads it back' -ForEach @(
        @{ State = 'NotSetUp'; Label = 'Not set up'; Ev = @{ Loaded = $true; AppPresent = $false } }
        @{ State = 'NoUse'; Label = 'No sign-ins recorded'; Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = 0 } }
        @{ State = 'InUse'; Label = 'Sign-ins recorded'; Ev = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 1 } }
    ) {
        $cell = Get-LoaAvdEvidenceLabel -Tenant @{ AvdEvidence = $Ev }
        $cell | Should -BeExactly $Label
        ConvertFrom-LoaAvdEvidenceLabel -Text $cell | Should -BeExactly $State
    }
    It 'writes a blank cell where nothing was established: <Case>' -ForEach @(
        @{ Case = 'no key'; Tenant = @{} }, @{ Case = 'no tenant'; Tenant = $null }
        @{ Case = 'not run'; Tenant = @{ AvdEvidence = @{ Loaded = $false; FailureReason = 'NotRun' } } }
        @{ Case = 'cut-off read'; Tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 0 } } }
    ) {
        $cell = Get-LoaAvdEvidenceLabel -Tenant $Tenant
        $cell | Should -BeOfType ([string])
        $cell | Should -BeExactly ''
    }
    It 'reads <Text> as Unknown' -ForEach @(
        @{ Text = '' }, @{ Text = $null }, @{ Text = 'not set up' }, @{ Text = 'Not set up ' }, @{ Text = 'No' }, @{ Text = 'Unknown' }, @{ Text = 'NotSetUp' }
    ) {
        ConvertFrom-LoaAvdEvidenceLabel -Text $Text | Should -BeExactly 'Unknown'
    }
    It 'is the last column of the row, filled from the context, and survives the CSV' {
        $run = script:Get-RouteRun @('SPE_E3') -Set { param($c) $c.AvdEvidence = 'Not set up' }
        $names = @($run.Row.PSObject.Properties.Name)
        $names.Count | Should -Be 127
        $names[-1] | Should -BeExactly 'Azure Virtual Desktop Evidence'
        $run.Csv.'Azure Virtual Desktop Evidence' | Should -BeExactly 'Not set up'
        (script:Get-RouteRun @('SPE_E3')).Csv.'Azure Virtual Desktop Evidence' | Should -BeExactly ''
    }
    It 'offers <Tier> to <Sku> only on a cell that clears the tenant' -ForEach @(
        @{ Sku = 'SPE_E3'; Current = 'E3'; Tier = 'E1' }, @{ Sku = 'SPE_E3'; Current = 'E3'; Tier = 'ExoOnly' }
        @{ Sku = 'SPB'; Current = 'BusinessPremium'; Tier = 'BusinessBasic' }, @{ Sku = 'SPE_E5'; Current = 'E5'; Tier = 'E1' }
    ) {
        $row = (script:Get-RouteRun @($Sku)).Csv
        $row.Assessment = ''; $row.'All Tags' = ''; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = ''
        $ask = { param($r) InModuleScope TargetLicense -Parameters @{ r = $r; tier = $Tier; cur = $Current; base = $Sku; sd = $script:sku } {
            @((Get-TargetLicenseBlockers -UserRow $r -CandidateTier $tier -CurrentTier $cur -Family 'Enterprise' -CurrentBaseSku $base -SkuData $sd).Codes) } }
        foreach ($clear in 'Not set up', 'No sign-ins recorded') {
            $row.'Azure Virtual Desktop Evidence' = $clear
            @(& $ask $row) | Should -Not -Contain 'AVD_RIGHTS' -Because $clear
        }
        foreach ($held in 'Sign-ins recorded', '', 'not set up', 'Unknown') {
            $row.'Azure Virtual Desktop Evidence' = $held
            @(& $ask $row) | Should -Contain 'AVD_RIGHTS' -Because "cell '$held'"
        }
        $old = $row | Select-Object -ExcludeProperty 'Azure Virtual Desktop Evidence'
        @(& $ask $old) | Should -Contain 'AVD_RIGHTS' -Because 'an export without the column establishes nothing'
    }
    It 'still withholds F1 from Microsoft 365 F3 on a cleared tenant, as card 265 does' {
        $row = (script:Get-RouteRun @('SPE_F1')).Csv
        $row.Assessment = ''; $row.'All Tags' = ''; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = ''
        $row.'Azure Virtual Desktop Evidence' = 'Not set up'
        $codes = InModuleScope TargetLicense -Parameters @{ r = $row; sd = $script:sku } {
            @((Get-TargetLicenseBlockers -UserRow $r -CandidateTier 'F1' -CurrentTier 'F3' -Family 'Enterprise' -CurrentBaseSku 'SPE_F1' -SkuData $sd).Codes) }
        $codes | Should -Contain 'AVD_RIGHTS'
    }
    It 'the orchestrator stamps the cell once per account from the tenant' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\Invoke-M365LOA.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $stamps = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$ctx.AvdEvidence' }, $true))
        $stamps.Count | Should -Be 1
        $stamps[0].Right.Extent.Text | Should -BeExactly 'Get-LoaAvdEvidenceLabel -Tenant $TenantContext'
    }
}

Describe 'The seat sweep reaches the tenant reading' {
    BeforeAll {
        $root = (Resolve-Path "$PSScriptRoot\..").Path
        $jobPath = Join-Path $TestDrive 'avd-job.json'; $outPath = Join-Path $TestDrive 'avd-seats.json'; $wrapper = Join-Path $TestDrive 'avd-wrapper.ps1'
        @{ Root = $root; GridPath = "$root\tools\SeatSweep.Grid.psd1"; OutPath = $outPath; Label = 'avd'
           ScannerPath = "$root\tests\ScenarioTagScanner.psm1"; Families = @('Enterprise'); PstnData = @($false)
           Shapes = @('nonGuestEmailOnly', 'nonGuestEmailOnlyAvdUnread', 'nonGuestEmailOnlyAvdInUse', 'nonGuestEmailOnlyAvdNoUse', 'nonGuestActive', 'nonGuestActiveAvdUnread',
                      'nonGuestNoAct', 'nonGuestNoActAvdUnread', 'nonGuestNoActAvdInUse', 'exMeasuredLegacy', 'exMeasuredLegacyAvdUnread', 'exMeasuredLegacyAvdInUse')
           Stacks = @('SPE_E3', 'SPB', 'ENTERPRISEPACK') } | ConvertTo-Json | Set-Content -LiteralPath $jobPath -Encoding utf8
        Set-Content -LiteralPath $wrapper -Encoding utf8 -Value @("using module '$root\modules\Classes.psm1'", "& '$root\tools\SeatSweep.Worker.ps1' -JobPath '$jobPath'", 'exit $LASTEXITCODE')
        $script:avdSweepLog = & pwsh -NoProfile -File $wrapper 2>&1
        $script:avdSweep = Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json
    }
    It 'evaluates every asked seat without a scenario error' {
        @($script:avdSweep.seats).Count | Should -Be 36 -Because (@($script:avdSweepLog) -join "`n")
        $script:avdSweep.scenarioErrors | Should -Be 0
    }
    It '<Tag> on <Stack>, <Shape>: <Outcome>' -ForEach @(
        @{ Tag = 'E3_TO_E1'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailOnly'; Outcome = 'booked' }
        @{ Tag = 'E3_TO_E1'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailOnlyAvdUnread'; Outcome = 'held' }
        @{ Tag = 'E3_TO_E1'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailOnlyAvdInUse'; Outcome = 'held' }
        @{ Tag = 'E3_TO_E1'; Stack = 'SPE_E3'; Shape = 'nonGuestEmailOnlyAvdNoUse'; Outcome = 'booked' }
        @{ Tag = 'NO_ACTIVITY'; Stack = 'SPE_E3'; Shape = 'nonGuestNoAct'; Outcome = 'booked' }
        @{ Tag = 'NO_ACTIVITY'; Stack = 'SPE_E3'; Shape = 'nonGuestNoActAvdUnread'; Outcome = 'held' }
        @{ Tag = 'NO_ACTIVITY'; Stack = 'SPE_E3'; Shape = 'nonGuestNoActAvdInUse'; Outcome = 'held' }
        @{ Tag = 'NO_ACTIVITY'; Stack = 'ENTERPRISEPACK'; Shape = 'nonGuestNoActAvdUnread'; Outcome = 'booked' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E3'; Shape = 'exMeasuredLegacy'; Outcome = 'booked' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E3'; Shape = 'exMeasuredLegacyAvdUnread'; Outcome = 'held' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'SPE_E3'; Shape = 'exMeasuredLegacyAvdInUse'; Outcome = 'held' }
        @{ Tag = 'LEGACY_SERVICE'; Stack = 'ENTERPRISEPACK'; Shape = 'exMeasuredLegacyAvdUnread'; Outcome = 'booked' }
        @{ Tag = 'BIZ_PREMIUM_WASTE'; Stack = 'SPB'; Shape = 'nonGuestActive'; Outcome = 'booked' }
        @{ Tag = 'BIZ_PREMIUM_WASTE'; Stack = 'SPB'; Shape = 'nonGuestActiveAvdUnread'; Outcome = 'held' }
        # Office 365 E3 carries no such rights: the reading changes nothing.
        @{ Tag = 'E3_TO_E1'; Stack = 'ENTERPRISEPACK'; Shape = 'nonGuestEmailOnly'; Outcome = 'booked' }
        @{ Tag = 'E3_TO_E1'; Stack = 'ENTERPRISEPACK'; Shape = 'nonGuestEmailOnlyAvdUnread'; Outcome = 'booked' }
    ) {
        $seat = @($script:avdSweep.seats | Where-Object { $_.shape -eq $Shape -and $_.stack -eq $Stack })
        $seat.Count | Should -Be 1
        $cards = @($seat[0].recs | Where-Object { $_.tag -eq $Tag })
        $cards.Count | Should -Be 1
        if ($Outcome -eq 'booked') { [decimal]$cards[0].savings | Should -BeGreaterThan 0 }
        else {
            "$($cards[0].savings)" | Should -Not -BeNullOrEmpty
            [decimal]$cards[0].savings | Should -Be 0
            $cards[0].confidence | Should -BeExactly 'Review'
        }
    }
}
