using module ..\modules\Classes.psm1

# Card 265 (F3 to F1) and Azure Virtual Desktop. Microsoft 365 F3 gives a person access rights to Windows 10/11 Enterprise
# on Azure Virtual Desktop and F1 does not; the audit has no record of that use (audit finding 17). Known and possible use
# give the same inputs, so they give the same card. Every account, name and value here is synthetic.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
    $script:all = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:s265 = $script:all | Where-Object Tag -eq 'F3_TO_F1'
    $script:actions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..\remediation\RemediationActions.json')
    $script:upn = 'f3user@test.invalid'
    $script:f3NoTeams = 'Microsoft_365_F3_EEA_(no_Teams)'
    $script:vdaPlan = 'Virtualization Rights for Windows 10 (E3/E5+VDA)'

    # An F3 member with 12 Teams chats and a measured, unused mailbox: every other guard of card 265 is clear.
    function script:New-AvdCtx([string[]]$Skus = @('SPE_F1')) {
        $c = [UserContext]::new()
        $c.UPN = $script:upn; $c.IsLicensed = $true; $c.IsAccountEnabled = $true
        $c.CaPolicies = ''; $c.RiskPolicies = ''; $c.MdoPolicyCoverage = ''
        $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'; $c.ForwardingTarget = ''
        $c.HasArchiveMailbox = $false; $c.AutoExpandingArchive = $false; $c.HasCrossPremisesArchive = $false; $c.ArchiveStatus = 'None'
        $c.SignInDataLoaded = $true; $c.LastSignIn = '2025-03-01'; $c.DaysSinceSignIn = 10
        $c.SkuList = $Skus; $c.AssignedSkus = $Skus -join '; '
        $c.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:sku.SuiteIncludes
        $c.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0
        [decimal]$monthly = 0; foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $c.MonthlyCost = $monthly; $c.AnnualCost = [math]::Round($monthly * 12, 2)
        $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
        $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '1048576' }
        $c.MailboxSizeMB = 1
        $c.TeamsChatMsg = 12; $c.HasAnyActivity = $true
        $c
    }
    function script:New-AvdTenant([hashtable]$OffPlans = @{}) {
        $off = @{}; if ($OffPlans.Count) { $off[$script:upn] = $OffPlans }
        @{ SkuData = $script:sku; AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'TeamsDeviceData', 'EmailAppUsageData')
           ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
           UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $off; Lookups = @{ Activations = @{} }; ExoConnected = $true
           ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0
                               DlpUserScope = @{}; DlpSenderGroups = @{}
                               DlpIdentityUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:upn), [StringComparer]::OrdinalIgnoreCase) } }
    }
    function script:Invoke-265($Ctx, $Tenant = (script:New-AvdTenant), $Prior = @{}) { & $script:s265.Evaluate $Ctx $Prior $Tenant }
    # The whole chain: all scenarios, the exported row, the remediation plan. Packages = the actual package objects.
    function script:Get-Run($Ctx, $Tenant = (script:New-AvdTenant), [string]$Only = '') {
        $recs = @(Invoke-Scenarios $script:all $Ctx $Tenant)
        if ($Only) { $recs = @($recs | Where-Object Tag -eq $Only) }
        $row = Build-UserRow -Context $Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory $recs) -SkuInventoryData @{}
        $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        @{ Recs = $recs; Row = $row; Plan = $plan; Card = @($recs | Where-Object Tag -eq 'F3_TO_F1')
           Packages = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }) }
    }
    function script:Assert-AvdHeld($Rec) {
        $Rec | Should -Not -BeNullOrEmpty
        $Rec.Savings | Should -Be 0d
        $Rec.Tier | Should -Be 2
        $Rec.Confidence | Should -Be 'Review'
        $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $Rec.Text | Should -Match 'includes access rights to Windows 10/11 Enterprise on Azure Virtual Desktop; .+ does not, and no other license on this account is shown to keep them\.'
        $Rec.Text | Should -Match 'The audit cannot see Azure Virtual Desktop use, so confirm that the user does not use it or holds another eligible license before any change\.'
        $Rec.Text | Should -Not -Match 'Potential annual savings|would reduce spend|would free'
    }
    function script:Assert-NoF1Move($Run) {
        @($Run.Packages | Where-Object { $_.Tags -contains 'F3_TO_F1' -or $_.Action -eq 'Downgrade F3 to F1' }).Count | Should -Be 0
        ConvertTo-StableDecimal $Run.Plan.TargetLicense.CommittedAnnualEUR | Should -Be 0d
        ConvertTo-StableDecimal $Run.Plan.TargetLicense.AdditionalAnnualEUR | Should -Be 0d
    }
}

Describe 'Card 265 holds F3 to F1 where no other license keeps the Azure Virtual Desktop rights' {
    It 'holds <Name> at EUR 0, shows the amount as a comparison, and enters no package' -ForEach @(
        @{ Name = 'Microsoft 365 F3 alone'; Sku = 'SPE_F1'; Amount = '76.32' }
        @{ Name = 'Microsoft 365 F3 without Teams alone'; Sku = 'Microsoft_365_F3_EEA_(no_Teams)'; Amount = '70.20' }
    ) {
        $run = script:Get-Run (script:New-AvdCtx @($Sku))
        $run.Card.Count | Should -Be 1
        script:Assert-AvdHeld $run.Card[0]
        $run.Card[0].Text | Should -Match "would otherwise save about .$([regex]::Escape($Amount))/yr -- shown for comparison only and not booked"
        ConvertTo-StableDecimal $run.Row.'Estimated Annual Savings (EUR)' | Should -Be 0d
        "$($run.Row.'Remediation Ineligible Tags')" | Should -Match 'F3_TO_F1'
        script:Assert-NoF1Move $run
    }

    It 'enters no package when the card is the only one on the row' {
        $run = script:Get-Run (script:New-AvdCtx) -Only 'F3_TO_F1'
        @($run.Recs).Count | Should -Be 1
        @($run.Packages).Count | Should -Be 0
    }

    It 'does not count <Name> as a license that keeps the rights' -ForEach @(
        @{ Name = 'an unattended Microsoft 365 E3'; Extra = 'SPE_E3_RPA1' }
        @{ Name = 'an unattended Microsoft 365 E3 without Teams'; Extra = 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License' }
        @{ Name = 'a Teams Rooms Pro license'; Extra = 'Microsoft_Teams_Rooms_Pro' }
        @{ Name = 'the E5 developer plan, which has no Windows plan'; Extra = 'DEVELOPERPACK_E5' }
        @{ Name = 'the E5 extra features, which have no Windows plan'; Extra = 'M365_E5_SUITE_COMPONENTS' }
        @{ Name = 'Office 365 E1'; Extra = 'STANDARDPACK' }
        @{ Name = 'a part number the catalogue does not know'; Extra = 'TOTALLY_UNKNOWN_SKU_XYZ' }
    ) {
        script:Assert-AvdHeld (script:Invoke-265 (script:New-AvdCtx @('SPE_F1', $Extra)))
    }

    It 'does not count a license an earlier card already takes' {
        $c = script:New-AvdCtx @('SPE_F1', 'SPE_E3')
        $run = script:Get-Run $c
        $e3 = @($run.Recs | Where-Object Tag -eq 'E3_TO_E1')
        $e3.Count | Should -Be 1 -Because 'non-vacuity: 255 proposes the E3 for a smaller plan on this account'
        $e3[0].Savings | Should -BeGreaterThan 0
        script:Assert-AvdHeld $run.Card[0]
        @($run.Packages | Where-Object { $_.Tags -contains 'F3_TO_F1' }).Count | Should -Be 0
        # The same license counts where no earlier card takes it.
        (script:Invoke-265 $c).Savings | Should -Be 76.32d
    }

    It 'does not count a Windows license that card 215 proposes to remove, which that card books without naming it' {
        $c = script:New-AvdCtx @('SPE_F1', 'WIN10_PRO_ENT_SUB')
        $t = script:New-AvdTenant
        $t.Lookups.Activations = @{ $script:upn = @([pscustomobject]@{ 'User Principal Name' = $script:upn; 'Product Type' = 'Microsoft 365 Apps'; Windows = '0'; Mac = '1'; 'Windows 10 Mobile' = '0'; iOS = '1'; Android = '0' }) }
        $run = script:Get-Run $c $t
        $waste = @($run.Recs | Where-Object Tag -eq 'WINDOWS_WASTE')
        $waste.Count | Should -Be 1
        $waste[0].Savings | Should -Be 83.16d -Because 'non-vacuity: 215 books the removal of the Windows license'
        $waste[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'non-vacuity: and does not name it'
        script:Assert-AvdHeld $run.Card[0]
        ConvertTo-StableDecimal $run.Row.'Estimated Annual Savings (EUR)' | Should -Be 83.16d
        script:Assert-NoF1Move $run
    }

    It 'verifies no license beside a booked <Tag> card that names none: <Held>' -ForEach @(
        @{ Tag = 'BIZ_PREMIUM_WASTE'; Held = $true }, @{ Tag = 'LEGACY_SERVICE'; Held = $true }, @{ Tag = 'A_FUTURE_TAG'; Held = $true }
        @{ Tag = 'VISIO_SEEDED'; Held = $false }, @{ Tag = 'PBI_PRO_WASTE'; Held = $false }, @{ Tag = 'CPC_DORMANT'; Held = $false }, @{ Tag = 'CPC_NEVER_SIGNED_IN'; Held = $false }
        @{ Tag = 'CPC_LOW_USAGE'; Held = $false }, @{ Tag = 'INTUNE_DEVICE_STALE'; Held = $false }, @{ Tag = 'INTUNE_DEVICE_NEVER_SYNCED'; Held = $false }
    ) {
        $card = [Recommendation]::new(); $card.Tag = $Tag; $card.Savings = 10
        $rec = script:Invoke-265 (script:New-AvdCtx @('SPE_F1', 'SPB')) (script:New-AvdTenant) @{ $Tag = @($card) }
        if ($Held) { script:Assert-AvdHeld $rec } else { $rec.Savings | Should -Be 76.32d }
        # A card without any metadata names no license either.
        $bare = [Recommendation]::new(); $bare.Tag = $Tag; $bare.Savings = 10; $bare.Metadata = $null
        (script:Invoke-265 (script:New-AvdCtx @('SPE_F1', 'SPB')) (script:New-AvdTenant) @{ $Tag = @($bare) }).Savings | Should -Be $(if ($Held) { 0d } else { 76.32d })
        # The same card at EUR 0 takes nothing.
        $card.Savings = 0
        (script:Invoke-265 (script:New-AvdCtx @('SPE_F1', 'SPB')) (script:New-AvdTenant) @{ $Tag = @($card) }).Savings | Should -Be 76.32d
    }

    It 'counts a license named by a card that books nothing' {
        $zero = [Recommendation]::new(); $zero.Tag = 'E3_TO_E1'; $zero.Savings = 0; $zero.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3')
        (script:Invoke-265 (script:New-AvdCtx @('SPE_F1', 'SPE_E3')) (script:New-AvdTenant) @{ E3_TO_E1 = @($zero) }).Savings | Should -Be 76.32d
    }

    # Plan names: Microsoft's service plan reference, read 2026-12-19.
    It 'does not count <Sku> with its Windows plan switched off, and counts it with another plan off' -ForEach @(
        @{ Sku = 'WIN10_PRO_ENT_SUB'; Plan = 'WIN10_PRO_ENT_SUB' }
        @{ Sku = 'SPE_E3'; Plan = 'WIN10_PRO_ENT_SUB' }
        @{ Sku = 'WIN10_VDA_E3'; Plan = 'Virtualization Rights for Windows 10 (E3/E5+VDA)' }
        @{ Sku = 'SPB'; Plan = 'WINBIZ' }
        @{ Sku = 'Microsoft_365_F3_EEA_(no_Teams)'; Plan = 'WIN10_ENT_LOC_F1' }
    ) {
        $c = script:New-AvdCtx @('SPE_F1', $Sku)
        script:Assert-AvdHeld (script:Invoke-265 $c (script:New-AvdTenant @{ $Sku = @($Plan) }))
        (script:Invoke-265 $c (script:New-AvdTenant @{ $Sku = @('UNIVERSAL_PRINT_01') })).Savings | Should -Be 76.32d
    }

    It 'holds where the switched-off plans were not read: <Name>' -ForEach @(
        @{ Name = 'no map'; Set = { param($t) $t.Remove('UserLicenseOffTokensMap') } }
        @{ Name = 'an empty value'; Set = { param($t) $t.UserLicenseOffTokensMap = $null } }
    ) {
        $t = script:New-AvdTenant; & $Set $t
        script:Assert-AvdHeld (script:Invoke-265 (script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3')) $t)
    }

    It 'gives a guest no exception' {
        $c = script:New-AvdCtx; $c.IsGuest = $true
        script:Assert-AvdHeld (script:Invoke-265 $c)
    }

    It 'keeps the SharePoint, hold and audit-log sentences beside the Azure Virtual Desktop question' {
        $c = script:New-AvdCtx; $c.SPTotal = 4
        $rec = script:Invoke-265 $c
        script:Assert-AvdHeld $rec
        $rec.Text | Should -Match 'SharePoint activity in the period \(4 actions\)'
        $rec.Text | Should -Match 'would otherwise save about .76\.32/yr -- shown for comparison only'

        $c = script:New-AvdCtx; $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = @('LitigationHold')
        $rec = script:Invoke-265 $c
        script:Assert-AvdHeld $rec
        $rec.Text | Should -Match 'blocks the swap until it is released'

        $c = script:New-AvdCtx
        $t = script:New-AvdTenant
        $t.AuditLogLoaded = $true; $t.AuditLogComplete = $true; $t.AuditLogWindowDays = 90; $t.AuditLogDaysRead = 90
        $t.AuditLogConfirmedFamilies = @('powerapps'); $t.AuditLogFamilies = @('powerapps'); $t.AuditLogProfile = @{ $script:upn = @{ AppLaunches = 3 } }
        Set-AuditLogContextFields -Ctx $c -Upn $script:upn -Tenant $t
        $rec = script:Invoke-265 $c $t
        script:Assert-AvdHeld $rec
        $rec.Text | Should -Match 'F1 includes no Power Apps or Power Automate'
    }
}

Describe 'Card 265 books where another license keeps the Azure Virtual Desktop rights' {
    It 'books EUR 76.32 beside <Sku> and names it as the license to keep' -ForEach @(
        @{ Sku = 'WIN10_VDA_E3' }, @{ Sku = 'WIN10_VDA_E5' }, @{ Sku = 'WIN10_PRO_ENT_SUB' }, @{ Sku = 'E3_VDA_only' }, @{ Sku = 'WIN_ENT_E5' }
        @{ Sku = 'SPB' }, @{ Sku = 'SPE_E3' }, @{ Sku = 'SPE_E5' }
        @{ Sku = 'WIN10_ENT_A3_FAC' }, @{ Sku = 'WIN10_ENT_A3_STU' }, @{ Sku = 'WIN10_ENT_A5_FAC' }
    ) {
        $rec = script:Invoke-265 (script:New-AvdCtx @('SPE_F1', $Sku))
        $rec.Savings | Should -Be 76.32d
        $rec.Confidence | Should -Be 'Medium'
        $rec.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $rec.Text | Should -BeLikeExactly "* NOTE: keep $(Resolve-SkuFriendlyName $Sku) -- it carries the Azure Virtual Desktop access rights that would leave with Microsoft 365 F3.*"
        $rec.Text | Should -Not -Match 'The audit cannot see Azure Virtual Desktop use'
        $rec.Text | Should -Match 'Potential annual savings: .76\.32$'
    }

    It 'files the booked seat as Downgrade F3 to F1' {
        $run = script:Get-Run (script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3'))
        $package = @($run.Packages | Where-Object { $_.Action -eq 'Downgrade F3 to F1' })
        $package.Count | Should -Be 1
        $package[0].UserCount | Should -Be 1
        "$($package[0].Steps)" | Should -Match 'Azure Virtual Desktop'
    }

    It 'leaves Office 365 F3 at EUR 11.40 without a word on Azure Virtual Desktop: <Sku>' -ForEach @(@{ Sku = 'DESKLESSPACK' }) {
        $rec = script:Invoke-265 (script:New-AvdCtx @($Sku))
        $rec.Savings | Should -Be 11.40d
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Not -Match 'Azure Virtual Desktop'
    }
}

Describe 'The guards before the Azure Virtual Desktop question stay first' {
    It 'keeps the mailbox hold card as it was' {
        $c = script:New-AvdCtx; $c.ForwardingTarget = 'colleague@test.invalid'
        $rec = script:Invoke-265 $c
        $rec.Savings | Should -Be 0d
        $rec.Text | Should -Match 'The mailbox may still be needed'
        $rec.Text | Should -Not -Match 'Azure Virtual Desktop'
    }

    It 'records the Exchange plan that keeps the mailbox on the Azure Virtual Desktop card too' {
        $c = script:New-AvdCtx @('SPE_F1', 'EXCHANGESTANDARD'); $c.ForwardingTarget = 'colleague@test.invalid'
        $rec = script:Invoke-265 $c
        script:Assert-AvdHeld $rec
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD')
        $run = script:Get-Run $c
        @($run.Recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' -and $_.Savings -gt 0 }).Count | Should -Be 0
    }

    It 'files the Cloud PC card alone under no package' {
        $c = script:New-AvdCtx @('SPE_F1', 'CPC_E_2C_8GB_128GB')
        $run = script:Get-Run $c -Only 'F3_TO_F1'
        $run.Card[0].Savings | Should -Be 0d
        $run.Card[0].Confidence | Should -Be 'Review'
        $run.Card[0].Text | Should -Match 'would break the Cloud PC assignment'
        $run.Card[0].Text | Should -Not -Match 'Azure Virtual Desktop'
        $run.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        @($run.Packages).Count | Should -Be 0
        script:Assert-NoF1Move $run
    }
}

Describe 'The right-sizing view offers no F1 where the Azure Virtual Desktop rights are not shown to stay' {
    BeforeAll {
        function script:Get-Model([string]$Licenses, [hashtable]$OffPlans = @{}, [switch]$NoCard) {
            $run = script:Get-Run (script:New-AvdCtx ($Licenses -split '; ')) (script:New-AvdTenant $OffPlans)
            $row = @(@($run.Row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)[0]
            if ($NoCard) { $row.Assessment = ''; $row.'All Tags' = ''; $row.'Remediation Ineligible Tags' = ''; $row.'Savings Breakdown' = '' }
            Build-TargetLicenseModel -UserRow $row -SkuData $script:sku
        }
    }
    It 'withholds it on <Sku> alone, also without a card' -ForEach @(@{ Sku = 'SPE_F1' }, @{ Sku = 'Microsoft_365_F3_EEA_(no_Teams)' }) {
        foreach ($model in (script:Get-Model $Sku), (script:Get-Model $Sku -NoCard)) {
            $model.TargetBaseSku | Should -Be $Sku
            @($model.BlockCodes) | Should -Contain 'AVD_RIGHTS'
            $model.Evidence | Should -Match 'cannot confirm that another license keeps them -- target base kept as current'
        }
    }
    It 'offers it beside a Windows license, unless card 265 asks the question' {
        (script:Get-Model 'SPE_F1; WIN10_VDA_E3').TargetBaseSku | Should -Be 'M365_F1'
        $held = script:Get-Model 'SPE_F1; WIN10_VDA_E3' @{ WIN10_VDA_E3 = @($script:vdaPlan) }
        $held.TargetBaseSku | Should -Be 'SPE_F1'
        @($held.BlockCodes) | Should -Contain 'AVD_RIGHTS'
    }
    # Card 265 holds the move for the mailbox here, so the view shows no F1 either way (register item 8, tests/RightSizingCardAgreement.Tests.ps1).
    # What these cases pin is that the Azure Virtual Desktop question is still raised beside that hold, and only where it is open.
    It 'withholds it beside a Windows license where another card-265 path leaves the question unasked: <Name>' -ForEach @(
        @{ Name = 'the plan is off and the mailbox is forwarded'; Off = $true; Set = { param($c) $c.ForwardingTarget = 'colleague@test.invalid' } }
        @{ Name = 'the row has no switched-off plans column'; Drop = 'Disabled Plans'; Set = { param($c) $c.ForwardingTarget = 'colleague@test.invalid' } }
        @{ Name = 'another card books'; Booked = 'ANY_OTHER_CARD=10.00'; Set = { param($c) $c.ForwardingTarget = 'colleague@test.invalid' } }
    ) {
        function script:Get-ViewRow([bool]$PlanOff) {
            $c = script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3'); & $Set $c
            $run = script:Get-Run $c (script:New-AvdTenant $(if ($PlanOff) { @{ WIN10_VDA_E3 = @($script:vdaPlan) } } else { @{} }))
            $row = @(@($run.Row) | ConvertTo-Csv | ConvertFrom-Csv)[0]
            $row.'Disabled Plans' = if ($PlanOff) { $script:vdaPlan } else { '' }
            $row
        }
        $control = Build-TargetLicenseModel -UserRow (script:Get-ViewRow $false) -SkuData $script:sku
        @($control.BlockCodes) | Should -Contain 'F3_TO_F1_HELD' -Because 'control: with the plan on, the hold of card 265 alone keeps the plan'
        @($control.BlockCodes) | Should -Not -Contain 'AVD_RIGHTS' -Because 'control: with the plan on, the Windows license answers the question'
        $row = script:Get-ViewRow ([bool]$Off)
        if ($Drop) { $row.PSObject.Properties.Remove($Drop) }
        if ($Booked) { $row.'Savings Breakdown' = $Booked }
        $model = Build-TargetLicenseModel -UserRow $row -SkuData $script:sku
        $model.TargetBaseSku | Should -Be 'SPE_F1'
        @($model.BlockCodes) | Should -Contain 'AVD_RIGHTS'
    }
    It 'shows no F1 where mail is read, and does not reach the question: the usage itself gives F3' {
        $c = script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3'); $c.EmailRead = 3; $c.Email.'Read Count' = '3'
        $run = script:Get-Run $c (script:New-AvdTenant @{ WIN10_VDA_E3 = @($script:vdaPlan) })
        $row = @(@($run.Row) | ConvertTo-Csv | ConvertFrom-Csv)[0]
        $row.'Disabled Plans' = $script:vdaPlan
        $model = Build-TargetLicenseModel -UserRow $row -SkuData $script:sku
        $model.TargetBaseSku | Should -Be 'SPE_F1'
        $model.Blocked | Should -BeFalse
        @($model.BlockCodes) | Should -Not -Contain 'AVD_RIGHTS'
    }
    It 'withholds it where card 215 books the Windows license and card 265 holds the move for the mailbox' {
        $c = script:New-AvdCtx @('SPE_F1', 'WIN10_PRO_ENT_SUB'); $c.ForwardingTarget = 'colleague@test.invalid'
        $control = @(@((script:Get-Run $c).Row) | ConvertTo-Csv | ConvertFrom-Csv)[0]
        @((Build-TargetLicenseModel -UserRow $control -SkuData $script:sku).BlockCodes) | Should -Not -Contain 'AVD_RIGHTS' -Because 'control: while card 215 does not book, the Windows license answers the question'
        $t = script:New-AvdTenant
        $t.Lookups.Activations = @{ $script:upn = @([pscustomobject]@{ 'User Principal Name' = $script:upn; 'Product Type' = 'Microsoft 365 Apps'; Windows = '0'; Mac = '1'; 'Windows 10 Mobile' = '0'; iOS = '1'; Android = '0' }) }
        $run = script:Get-Run $c $t
        "$($run.Row.'Savings Breakdown')" | Should -Match 'WINDOWS_WASTE=83\.16' -Because 'non-vacuity: 215 books'
        $run.Card[0].Text | Should -Match 'The mailbox may still be needed' -Because 'non-vacuity: 265 does not ask the question here'
        script:Assert-NoF1Move $run
        $model = Build-TargetLicenseModel -UserRow @(@($run.Row) | ConvertTo-Csv | ConvertFrom-Csv)[0] -SkuData $script:sku
        @($model.BlockCodes) | Should -Contain 'AVD_RIGHTS'
        # A license does keep the rights on this row, so the reason may not say that none does.
        $model.Evidence | Should -Match 'cannot confirm that another license keeps them'
        $model.Evidence | Should -Not -Match 'no other license'
    }
    It 'reads a switched-off Windows plan back from the exported cell' {
        $c = script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3'); $c.ForwardingTarget = 'colleague@test.invalid'
        $recs = @(Invoke-Scenarios $script:all $c (script:New-AvdTenant @{ WIN10_VDA_E3 = @($script:vdaPlan) }))
        $off = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:vdaPlan, 'UNIVERSAL_PRINT_01'), [StringComparer]::OrdinalIgnoreCase)
        $row = Build-UserRow -Context $c -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory $recs) -SkuInventoryData @{ UserDisabledPlansMap = @{ $script:upn = $off } }
        $csv = @(@($row) | ConvertTo-Csv | ConvertFrom-Csv)[0]
        "$($csv.'Disabled Plans')" | Should -Match 'Virtualization Rights'
        @((Build-TargetLicenseModel -UserRow $csv -SkuData $script:sku).BlockCodes) | Should -Contain 'AVD_RIGHTS'
    }
    It 'follows card 265 where it booked the move, also with the Windows plan of another license off' {
        $run = script:Get-Run (script:New-AvdCtx @('SPE_F1', 'WIN10_VDA_E3'))
        $row = @(@($run.Row) | ConvertTo-Csv | ConvertFrom-Csv)[0]
        "$($row.'Savings Breakdown')" | Should -Match 'F3_TO_F1=76\.32'
        $row.'Disabled Plans' = 'WIN10_ENT_LOC_F1'
        (Build-TargetLicenseModel -UserRow $row -SkuData $script:sku).TargetBaseSku | Should -Be 'M365_F1'
    }
    It 'asks nothing of Office 365 F3: F1 where card 265 booked it, and no Azure Virtual Desktop reason where it did not' {
        (script:Get-Model 'DESKLESSPACK').TargetBaseSku | Should -Be 'M365_F1'
        $noCard = script:Get-Model 'DESKLESSPACK' -NoCard
        $noCard.TargetBaseSku | Should -Be 'DESKLESSPACK'
        @($noCard.BlockCodes) | Should -Contain 'F3_TO_F1_NOT_PROPOSED'
        @($noCard.BlockCodes) | Should -Not -Contain 'AVD_RIGHTS'
    }
}
