# TeamsTrialTransition.Tests.ps1 -- audit finding 45: a Teams trial is called safe to remove only where a paid license keeps Teams.
#
# Before: 165-ViralCleanup put every trial license of an account with a "paid suite" in the executable package "Remove
# viral/exploratory licenses", also where the trial was the only license with Teams.
# Now: Get-LoaRetainedTeamsState answers Kept, None or Unknown for the licenses that stay after every proposed removal. Kept: the
# cleanup card as before. None or Unknown: the Teams trial leaves that card for TEAMS_TRIAL_TRANSITION (Tier 2, Review, priority
# 9999, EUR 0, marked ineligible for remediation), and a Power Apps or Power Automate trial keeps its cleanup.
#
# Driven through Build-UserContext, the scenarios, the CSV row, the remediation plan and the rendered page. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:ttRoot = Split-Path -Parent $PSScriptRoot
    foreach ($module in 'Helpers', 'GraphCollection', 'UserContext', 'SkuInventory', 'ScenarioEngine', 'OutputWriter', 'TagDisplay', 'AssessmentText', 'RemediationEngine', 'RemediationText') {
        Import-Module "$script:ttRoot\modules\$module.psm1" -Force -DisableNameChecking
    }
    $script:ttSkuData = Initialize-SkuData -ScriptRoot $script:ttRoot -WarningAction SilentlyContinue 6> $null
    $script:ttScenarios = @(Import-Scenarios -Path (Join-Path $script:ttRoot 'scenarios'))
    $script:tt165 = @($script:ttScenarios | Where-Object { $_.Tag -eq 'VIRAL_CLEANUP' })
    $script:ttActions = Import-RemediationActions -Path (Join-Path $script:ttRoot 'remediation\RemediationActions.json')
    $script:ttUpn = 'user@contoso.com'
    $script:ttCleanupAction = 'Remove viral/exploratory licenses'

    # One signed-in account that attended 32 Teams meetings. Off: part number -> plans switched off on that license.
    # Prior: cards of earlier scenarios, a stub each, for a claim this account's own data does not produce.
    function script:Invoke-TtSeat {
        param(
            [string[]]$Skus, [hashtable]$Off = @{}, [string[]]$DropMap = @(), [object[]]$Prior = @(), [switch]$AllScenarios,
            [scriptblock]$Mutate
        )
        $upn = $script:ttUpn
        $lookups = Build-ReportLookups -Reports @{
            activeUserDetail = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' })
            emailActivity = @(); mailboxUsage = @(); oneDriveUsage = @(); oneDriveActivity = @()
        } 6> $null
        $lookups.Activations = @{}
        $offEntry = @{}
        foreach ($key in $Off.Keys) { $offEntry[$key] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Off[$key]), [StringComparer]::OrdinalIgnoreCase) }
        $offMap = @{}
        if ($offEntry.Count) { $offMap[$upn] = $offEntry }
        $inv = @{
            LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ $upn = ($Skus -join '; ') }; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $offMap
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpMailboxHoldEvidence = @{ $upn = @{ State = 'None'; Kinds = [string[]]@() } }
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
            MailboxSweepLoaded = $true; RecipientSweepLoaded = $true; LkpRecipientType = @{}
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:ttSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.TeamsMeetings = 32; $ctx.TeamsTotal = 32; $ctx.HasAnyActivity = $true
        if ($Mutate) { & $Mutate $ctx }
        $tenant = @{
            SkuData = $script:ttSkuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $offMap
            CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true; Lookups = @{ Activations = @{} }
        }
        foreach ($name in $DropMap) { $tenant.Remove($name) }
        $stubs = @($Prior | ForEach-Object {
            $spec = $_
            @{ Tag = $spec.Tag; Category = 'Stub'; Tier = 2; Confidence = 'High'; Priority = 90
                Evaluate = {
                    $r = [Recommendation]::new()
                    $r.Tag = $spec.Tag; $r.Text = 'Stub.'; $r.Savings = $spec.Savings; $r.Tier = 2; $r.Confidence = 'High'
                    $r.Metadata['FlaggedSkus'] = [string[]]$spec.Skus
                    return $r
                }.GetNewClosure() }
        })
        $set = @($stubs) + @(if ($AllScenarios) { $script:ttScenarios } else { $script:tt165 })
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $ctx -TenantContext $tenant)
        @{
            Ctx = $ctx; Tenant = $tenant; Inv = $inv; Recs = $recs
            Cleanup = @($recs | Where-Object { $_.Tag -eq 'VIRAL_CLEANUP' }); Review = @($recs | Where-Object { $_.Tag -eq 'TEAMS_TRIAL_TRANSITION' })
        }
    }

    # The same seat as the product's outputs see it: row, CSV and back, plan.
    function script:Get-TtPlan {
        param([hashtable]$Seat)
        $recs = [Recommendation[]]@($Seat.Recs)
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $Seat.Inv
        $folder = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $folder -Timestamp '20261219_000000' 6> $null
        $imported = @(Import-Csv -LiteralPath $csv -Encoding UTF8)
        $plan = Build-RemediationPlan -UserRows $imported -ActionData $script:ttActions -Config @{ HourlyRateEUR = [decimal]125 }
        $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane) | Where-Object { $_ })
        @{
            Row = $imported[0]; Folder = $folder; Plan = $plan
            Mine = @($packages | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $script:ttUpn }).Count -gt 0 })
        }
    }

    function script:Assert-TtReview {
        param([hashtable]$Seat, [string[]]$Names)
        $Seat.Review.Count | Should -Be 1 -Because 'the trial may be the only license with Teams, so it needs the review card'
        $card = $Seat.Review[0]
        $card.Category | Should -BeExactly 'Teams Trial Transition'
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Priority | Should -Be 9999
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'an advisory claims no license'
        foreach ($name in $Names) { $card.Text | Should -Match ([regex]::Escape($name)) }
        $card.Text | Should -Match 'consider verifying or assigning a license with Teams first, and removing the trial only after that\.'
        $card.Text | Should -Match 'OneDrive and SharePoint rights'
        $card.Text | Should -Not -Match 'EUR|;|paid productivity suite'
        foreach ($sentence in ($card.Text -split '(?<=[.!?])\s+(?=[A-Z0-9])')) {
            @($sentence -split '\s+').Count | Should -BeLessOrEqual 40 -Because "the dashboards show '$sentence' as one bullet"
            $sentence | Should -Not -Match '^(This|That|It|These)\b'
        }
    }
}

Describe 'Finding 45 -- scenario 165 asks whether Teams stays before it calls a Teams trial safe to remove' {
    It '<Label>: transition review, no cleanup' -ForEach @(
        @{ Label = 'Microsoft 365 E3 (no Teams)'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY'); Off = @{}; Names = @('Microsoft Teams Exploratory, a trial or free license with Teams.'); Reason = 'No paid license that stays is shown to provide Teams\.' }
        @{ Label = 'Microsoft 365 E3 with its Teams plan off'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{ SPE_E3 = 'TEAMS1' }; Names = @('Microsoft Teams Exploratory'); Reason = 'The held Microsoft 365 E3 has its Microsoft Teams plan switched off for this account\. No paid license' }
        @{ Label = 'two Teams trials removed together'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY', 'TEAMS_FREE'); Off = @{}; Names = @('Microsoft Teams Exploratory and Microsoft Teams (Free), trial or free licenses with Teams.'); Reason = 'No paid license that stays' }
        @{ Label = 'a Teams Rooms license on a person'; Skus = @('Microsoft_Teams_Rooms_Pro', 'TEAMS_EXPLORATORY'); Off = @{}; Names = @('Microsoft Teams Exploratory'); Reason = 'A Teams Rooms license covers a meeting-room device, not a person\. No paid license' }
        @{ Label = 'Exchange Online (Plan 2)'; Skus = @('EXCHANGEENTERPRISE', 'TEAMS_EXPLORATORY'); Off = @{}; Names = @('Microsoft Teams Exploratory'); Reason = 'No paid license that stays' }
        @{ Label = 'Teams (Free) alone'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_FREE'); Off = @{}; Names = @('Microsoft Teams (Free), a trial or free license with Teams.'); Reason = 'No paid license that stays' }
    ) {
        $seat = Invoke-TtSeat -Skus $Skus -Off $Off
        $seat.Cleanup.Count | Should -Be 0 -Because 'the cleanup card feeds a package that removes what it names'
        Assert-TtReview -Seat $seat -Names $Names
        $seat.Review[0].Text | Should -Match $Reason
        $seat.Review[0].Text | Should -Not -Match 'could not be established'
    }

    It '<Label>: the cleanup card, word for word as before' -ForEach @(
        @{ Label = 'Microsoft 365 E3'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{} }
        @{ Label = 'Microsoft 365 E3 (no Teams) with a paid Teams license'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_EEA_New', 'TEAMS_EXPLORATORY'); Off = @{} }
        @{ Label = 'Microsoft 365 E3 with another plan off'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{ SPE_E3 = 'AAD_PREMIUM' } }
        @{ Label = 'Teams off on one license, on in another'; Skus = @('SPE_E3', 'STANDARDPACK', 'TEAMS_EXPLORATORY'); Off = @{ SPE_E3 = 'TEAMS1' } }
    ) {
        $seat = Invoke-TtSeat -Skus $Skus -Off $Off
        $seat.Review.Count | Should -Be 0
        $seat.Cleanup.Count | Should -Be 1
        $seat.Cleanup[0].Text | Should -BeExactly 'Viral/exploratory license(s) (Microsoft Teams Exploratory) are assigned alongside a paid productivity suite. These can cause provisioning conflicts in Entra ID. Removing the viral assignment(s) is worth considering.'
        $seat.Cleanup[0].Confidence | Should -BeExactly 'High'
        $seat.Cleanup[0].Priority | Should -Be 165
        $seat.Cleanup[0].Savings | Should -Be 0
    }

    It '<Label>: unknown is never worded as absent' -ForEach @(
        @{ Label = 'no per-license switched-off map'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Drop = @('UserLicenseOffTokensMap'); Reason = 'The audit did not read which plans are switched off in Microsoft 365 E3\.' }
        @{ Label = 'no per-user switched-off map'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Drop = @('UserDisabledPlansMap'); Reason = 'The audit did not read which plans are switched off in Microsoft 365 E3\.' }
        @{ Label = 'Teams Essentials, priced and without a plan list'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Teams_Ess', 'TEAMS_EXPLORATORY'); Drop = @(); Reason = 'The audit has no complete plan list for Microsoft Teams Essentials\.' }
        @{ Label = 'Power BI Pro beside a Teams Rooms license'; Skus = @('Microsoft_Teams_Rooms_Pro', 'POWER_BI_PRO', 'TEAMS_EXPLORATORY'); Drop = @(); Reason = 'The audit has no complete plan list for Power BI Pro\.' }
        @{ Label = 'the E5 developer suite, whose plan list leaves Teams out'; Skus = @('DEVELOPERPACK_E5', 'TEAMS_EXPLORATORY'); Drop = @(); Reason = 'The audit has no complete plan list for Microsoft 365 E5 Developer' }
    ) {
        $seat = Invoke-TtSeat -Skus $Skus -DropMap $Drop
        $seat.Cleanup.Count | Should -Be 0
        Assert-TtReview -Seat $seat -Names @('Microsoft Teams Exploratory')
        $seat.Review[0].Text | Should -Match $Reason
        $seat.Review[0].Text | Should -Match 'Whether a paid license that stays provides Teams could not be established\.'
        $seat.Review[0].Text | Should -Not -Match 'No paid license'
        $seat.Review[0].Text | Should -Not -Match 'Teams Rooms'
    }

    It 'a suite an earlier booked card takes away does not keep Teams, and the same card at EUR 0 takes nothing' {
        $booked = Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY' -Prior @(@{ Tag = 'TEAMS_UNBUNDLING'; Savings = 38.88d; Skus = @('SPE_E3') })
        $booked.Cleanup.Count | Should -Be 0
        Assert-TtReview -Seat $booked -Names @('Microsoft Teams Exploratory')
        $booked.Review[0].Text | Should -Match 'Another assessment on this account proposes to remove or replace Microsoft 365 E3\.'
        $hedged = Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY' -Prior @(@{ Tag = 'TEAMS_UNBUNDLING'; Savings = 0d; Skus = @('SPE_E3') })
        $hedged.Review.Count | Should -Be 0
        $hedged.Cleanup.Count | Should -Be 1
    }

    It 'a real 090 that books the move to the edition without Teams is such a claim' {
        $noTeamsUse = { param($c) $c.TeamsMeetings = 0; $c.TeamsTotal = 0; $c.EmailTotal = 400; $c.EmailSend = 200; $c.EmailRead = 200; $c.ActiveUser = $true }
        $seat = Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY' -AllScenarios -Mutate $noTeamsUse
        @($seat.Recs | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' -and $_.Savings -gt 0 }).Count | Should -Be 1 -Because 'the fixture must reach the booked swap, or this proves nothing'
        $seat.Cleanup.Count | Should -Be 0
        Assert-TtReview -Seat $seat -Names @('Microsoft Teams Exploratory')
    }

    It 'no Teams meeting or chat does not make the trial replaceable' {
        $seat = Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY' -Mutate { param($c) $c.TeamsMeetings = 0; $c.TeamsTotal = 0 }
        $seat.Cleanup.Count | Should -Be 0
        Assert-TtReview -Seat $seat -Names @('Microsoft Teams Exploratory')
    }

    It 'a Teams trial beside a Power Apps and a Power Automate trial: two cards, each with its own licenses' {
        $mutate = { param($c) $c.LicenseAssignmentPath = 'Group'; $c.LicenseGroups = 'LIC-Trials'; $c.LicenseErrors = 'POWERAPPS_VIRAL: CountViolation; TEAMS_EXPLORATORY: MutuallyExclusiveViolation' }
        $seat = Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY', 'POWERAPPS_VIRAL', 'FLOW_P2_VIRAL' -Mutate $mutate
        Assert-TtReview -Seat $seat -Names @('Microsoft Teams Exploratory')
        $seat.Review[0].Text | Should -Not -Match 'Power A'
        $seat.Cleanup.Count | Should -Be 1
        $text = $seat.Cleanup[0].Text
        $text | Should -Match '^Viral/exploratory license\(s\) \(Microsoft Power Apps Plan 2 Trial; Power Automate Trial\) are assigned'
        $text | Should -Not -Match 'Teams'
        $text | Should -Match 'Microsoft Power Apps Plan 2 Trial: CountViolation\) -- the provisioning conflict'
        $text | Should -Match 'assigned through group-based licensing \(LIC-Trials\) -- removing the viral assignment\(s\) is worth considering'
        # With Teams kept, one card names all of them, as before.
        $kept = Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY', 'POWERAPPS_VIRAL'
        $kept.Review.Count | Should -Be 0
        $kept.Cleanup[0].Text | Should -Match '\(Microsoft Teams Exploratory; Microsoft Power Apps Plan 2 Trial\)'
    }

    It 'without a Teams trial nothing is asked: a Power Apps trial beside a suite without Teams keeps its cleanup' {
        $seat = Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'POWERAPPS_VIRAL'
        $seat.Review.Count | Should -Be 0
        $seat.Cleanup.Count | Should -Be 1
    }
}

Describe 'Finding 45 -- Get-LoaRetainedTeamsState' {
    BeforeAll {
        function script:Get-TtState {
            param([string[]]$Skus, [string[]]$Removed = @('TEAMS_EXPLORATORY', 'TEAMS_FREE'), [hashtable]$Off, $Prior, [bool]$Room = $false)
            $offMap = @{}
            if ($Off) { $offMap[$script:ttUpn] = $Off }
            $tenant = @{ SkuData = $script:ttSkuData; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $offMap }
            Get-LoaRetainedTeamsState -Ctx ([pscustomobject]@{ UPN = $script:ttUpn; SkuList = $Skus; IsRoomOrEquipment = $Room }) -Tenant $tenant -PriorResults $Prior -RemovedSkus $Removed
        }
    }

    It '<Label> -> <State>' -ForEach @(
        @{ Label = 'a suite with Teams'; Skus = @('SPE_E3'); State = 'Kept' }
        @{ Label = 'a standalone Teams license'; Skus = @('Microsoft_Teams_Enterprise_New'); State = 'Kept' }
        @{ Label = 'the trials alone'; Skus = @('TEAMS_EXPLORATORY', 'TEAMS_FREE'); State = 'None' }
        @{ Label = 'another free license'; Skus = @('EXCHANGEENTERPRISE', 'FLOW_FREE', 'TEAMS_COMMERCIAL_TRIAL'); State = 'None' }
        @{ Label = 'an edition named without Teams that has no plan list'; Skus = @('Contoso_Suite_(no_Teams)'); State = 'None' }
        @{ Label = 'a paid license without a plan list'; Skus = @('EXCHANGEENTERPRISE', 'POWER_BI_PRO'); State = 'Unknown' }
        @{ Label = 'a suite with Teams beside a license without a plan list'; Skus = @('SPE_E3', 'POWER_BI_PRO'); State = 'Kept' }
        @{ Label = 'a blank entry and a zero-width character'; Skus = @('', "SPE_E3$([char]0x200B)"); State = 'Kept' }
    ) { (Get-TtState -Skus $Skus).State | Should -BeExactly $State }

    It 'a Teams Rooms license counts on a room account only' {
        $person = Get-TtState -Skus 'Microsoft_Teams_Rooms_Pro'
        $person.State | Should -BeExactly 'None'
        @($person.RoomDevice) | Should -Be @('Microsoft_Teams_Rooms_Pro')
        (Get-TtState -Skus 'Microsoft_Teams_Rooms_Pro' -Room $true).State | Should -BeExactly 'Kept'
    }

    It 'a license named as removed never keeps Teams, and neither does one whose own plan is off' {
        (Get-TtState -Skus 'SPE_E3' -Removed 'SPE_E3').State | Should -BeExactly 'None'
        (Get-TtState -Skus 'SPE_E3', 'SPE_E5' -Off @{ SPE_E3 = @('TEAMS1') }).State | Should -BeExactly 'Kept' -Because 'the plan is off on the other license only'
        $off = Get-TtState -Skus 'SPE_E3' -Off @{ SPE_E3 = @('TEAMS1') }
        $off.State | Should -BeExactly 'None'
        @($off.PlanOff) | Should -Be @('SPE_E3')
    }

    It 'two earlier claims are both read (the claim set is not nested)' {
        $prior = @{
            TEAMS_UNBUNDLING = @([pscustomobject]@{ Savings = 10d; Metadata = @{ FlaggedSkus = @('SPE_E3') } })
            DUPLICATE        = @([pscustomobject]@{ Savings = 5d; Metadata = @{ FlaggedSkus = @('STANDARDPACK') } })
        }
        $state = Get-TtState -Skus 'SPE_E3', 'STANDARDPACK' -Prior $prior
        $state.State | Should -BeExactly 'None'
        @($state.Claimed) | Should -Be @('SPE_E3', 'STANDARDPACK')
    }

    It 'without a license catalogue the answer is Unknown, never Kept or None' {
        $tenant = @{ UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{} }
        $ctx = [pscustomobject]@{ UPN = $script:ttUpn; SkuList = @('SPE_E3'); IsRoomOrEquipment = $false }
        (Get-LoaRetainedTeamsState -Ctx $ctx -Tenant $tenant -PriorResults $null).State | Should -BeExactly 'Unknown'
    }
}

Describe 'Finding 45 -- the remediation plan names no Teams trial that may be the only license with Teams' {
    BeforeAll {
        function script:Get-TtHtml {
            param([string]$Folder)
            & (Join-Path $script:ttRoot 'postprocess\M365-RemediationPlan.ps1') -OutputFolder $Folder -TenantName 'Contoso' *> $null
            $page = @(Get-ChildItem -LiteralPath $Folder -Filter 'M365_RemediationPlan_*.html')
            $page.Count | Should -Be 1
            return Get-Content -LiteralPath $page[0].FullName -Raw -Encoding UTF8
        }
    }

    It 'CARD ALONE, <Label>: no package, nothing unplanned, no removal on the rendered page' -ForEach @(
        @{ Label = 'the trial is the only license with Teams'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY'); Off = @{}; Drop = @() }
        @{ Label = 'the Teams plan of the suite is off'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{ SPE_E3 = 'TEAMS1' }; Drop = @() }
        @{ Label = 'the switched-off plans were not read'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{}; Drop = @('UserLicenseOffTokensMap') }
        @{ Label = 'two Teams trials'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY', 'TEAMS_FREE'); Off = @{}; Drop = @() }
        @{ Label = 'a Teams Rooms license on a person'; Skus = @('Microsoft_Teams_Rooms_Pro', 'TEAMS_EXPLORATORY'); Off = @{}; Drop = @() }
        @{ Label = 'a license without a plan list'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Teams_Ess', 'TEAMS_EXPLORATORY'); Off = @{}; Drop = @() }
    ) {
        $run = Get-TtPlan -Seat (Invoke-TtSeat -Skus $Skus -Off $Off -DropMap $Drop)
        $run.Row.'All Tags' | Should -BeExactly 'TEAMS_TRIAL_TRANSITION'
        $run.Row.'Remediation Ineligible Tags' | Should -BeExactly 'TEAMS_TRIAL_TRANSITION'
        $run.Row.'Assessment Category' | Should -BeExactly 'Teams Trial Transition'
        $run.Row.'Estimated Annual Savings (EUR)' | Should -BeExactly '0'
        @($run.Mine | ForEach-Object { $_.Action }) | Should -BeNullOrEmpty
        @($run.Plan.Unplanned).Count | Should -Be 0
        Get-TtHtml -Folder $run.Folder | Should -Not -Match ([regex]::Escape($script:ttCleanupAction))
    }

    It 'POSITIVE CONTROL, <Label>: the cleanup keeps its package, on the rendered page too' -ForEach @(
        @{ Label = 'Teams in the suite'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY') }
        @{ Label = 'a paid standalone Teams license'; Skus = @('Microsoft_365_E3_(no_Teams)', 'Microsoft_Teams_EEA_New', 'TEAMS_EXPLORATORY') }
        @{ Label = 'Teams Essentials with a Microsoft Entra identity'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_ESSENTIALS_AAD', 'TEAMS_EXPLORATORY') }
    ) {
        $run = Get-TtPlan -Seat (Invoke-TtSeat -Skus $Skus)
        $run.Row.'Remediation Ineligible Tags' | Should -BeExactly ''
        $run.Mine.Count | Should -Be 1
        $run.Mine[0].Action | Should -BeExactly $script:ttCleanupAction
        "$($run.Mine[0].Steps)" | Should -Match 'Remove each license the viral/exploratory assessment names, and no other'
        $html = Get-TtHtml -Folder $run.Folder
        $html | Should -Match ([regex]::Escape($script:ttCleanupAction))
    }

    It 'a mixed account is in the cleanup package for its Power Apps trial, and the cleanup text names no Teams license' {
        $seat = Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY', 'POWERAPPS_VIRAL'
        $run = Get-TtPlan -Seat $seat
        $run.Row.'All Tags' | Should -BeExactly 'VIRAL_CLEANUP; TEAMS_TRIAL_TRANSITION'
        $run.Row.'Remediation Ineligible Tags' | Should -BeExactly 'TEAMS_TRIAL_TRANSITION'
        $run.Row.'Assessment Category' | Should -BeExactly 'Viral Cleanup' -Because 'the review never names the row beside another card'
        @($run.Mine | ForEach-Object { $_.Action }) | Should -Be @($script:ttCleanupAction)
        $instruction = @("$(@($run.Mine[0].Users)[0].Rec)" -split ' \| ')
        $instruction[0] | Should -Match 'Power Apps Plan 2 Trial'
        $instruction[0] | Should -Not -Match 'Teams'
        # The package shows the whole assessment, the review included, so its step has to say which licenses it means.
        ($instruction -join ' ') | Should -Match 'Microsoft Teams Exploratory'
        "$($run.Mine[0].Steps)" | Should -Match 'keep a Teams trial that a Teams Trial Transition review names'
    }

    It 'the mark alone keeps the tag out of a package, also if the catalogue gained an action for it' {
        $run = Get-TtPlan -Seat (Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY')
        $actions = Import-RemediationActions -Path (Join-Path $script:ttRoot 'remediation\RemediationActions.json')
        $actions.Actions.ContainsKey('TEAMS_TRIAL_TRANSITION') | Should -BeFalse -Because 'an entry would create a package'
        $actions.Actions['TEAMS_TRIAL_TRANSITION'] = $actions.Actions['VIRAL_CLEANUP']
        $count = { param($Row) $built = Build-RemediationPlan -UserRows @($Row) -ActionData $actions -Config @{ HourlyRateEUR = [decimal]125 }; @($built.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ }).Count }
        & $count $run.Row | Should -Be 0
        $unmarked = $run.Row.PSObject.Copy(); $unmarked.'Remediation Ineligible Tags' = ''
        & $count $unmarked | Should -Be 1 -Because 'without the mark the action applies, so the mark is what keeps it out'
    }

    It 'with every scenario the review moves no figure and no other card names the trial: <Label>' -ForEach @(
        @{ Label = 'E3 without Teams'; Skus = @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY'); Off = @{} }
        @{ Label = 'E3 with its Teams plan off'; Skus = @('SPE_E3', 'TEAMS_EXPLORATORY'); Off = @{ SPE_E3 = 'TEAMS1' } }
    ) {
        $seat = Invoke-TtSeat -Skus $Skus -Off $Off -AllScenarios
        Assert-TtReview -Seat $seat -Names @('Microsoft Teams Exploratory')
        @($seat.Recs | Where-Object { $_.Tag -ne 'TEAMS_TRIAL_TRANSITION' -and $_.Text -match 'Exploratory' } | ForEach-Object { $_.Tag }) | Should -BeNullOrEmpty
        $twin = @{ Ctx = $seat.Ctx; Inv = $seat.Inv; Recs = @($seat.Recs | Where-Object { $_.Tag -ne 'TEAMS_TRIAL_TRANSITION' }) }
        $with = (Get-TtPlan -Seat $seat).Row
        $without = (Get-TtPlan -Seat $twin).Row
        $with.'Estimated Annual Savings (EUR)' | Should -BeExactly $without.'Estimated Annual Savings (EUR)'
        $with.'Estimated Compliance Cost (EUR)' | Should -BeExactly $without.'Estimated Compliance Cost (EUR)'
    }
}

Describe 'Finding 45 -- the tag has its own place on every surface' {
    It 'is registered in all four maps and never names the row beside another card' {
        $display = Get-LoaTagDisplay
        $display.DisplayMap['TEAMS_TRIAL_TRANSITION'] | Should -BeExactly 'Teams Trial Transition'
        $display.RouteMap['TEAMS_TRIAL_TRANSITION'] | Should -BeExactly 'info'
        @($display.CategoryMap['TEAMS_TRIAL_TRANSITION']) | Should -Be @('Teams Trial Transition')
        $display.StyleMap['TEAMS_TRIAL_TRANSITION'] | Should -Not -BeNullOrEmpty
        @(Get-LoaNeverPrimaryWithPeersTags) | Should -Contain 'TEAMS_TRIAL_TRANSITION'
    }

    It 'the dashboard has a tile, a subtitle, a guide text and a colour, and the workbook a fill' {
        $heatmap = Get-Content -LiteralPath (Join-Path $script:ttRoot 'postprocess\M365-Heatmap.ps1') -Raw -Encoding UTF8
        $tile = [regex]::Match($heatmap, "Label='Teams Trial Transition';\s+Desc='([^']*)'; CatKey='([^']*)';\s+TagKey=@\('TEAMS_TRIAL_TRANSITION'\)")
        $tile.Success | Should -BeTrue
        'teams trial transition' | Should -Match $tile.Groups[2].Value
        $subtitle = [regex]::Match($heatmap, "'Teams Trial Transition'\s+= '([^']*)'")
        $subtitle.Success | Should -BeTrue
        foreach ($text in @($tile.Groups[1].Value, $subtitle.Groups[1].Value)) {
            $text | Should -Match 'absent or not established' -Because 'the tile also counts the accounts whose answer is unknown'
            $text.Length | Should -BeLessOrEqual 55
        }
        $heatmap | Should -Match "'Teams Trial Transition':'[^']*or the audit could not establish that\.[^']*No saving is counted\.'"
        $heatmap | Should -Match "'teams trial transition':\s*'#"
        Get-Content -LiteralPath (Join-Path $script:ttRoot 'postprocess\M365-SummaryXLS.ps1') -Raw | Should -Match "'Teams Trial Transition'\s*=\s*\[System\.Drawing\.Color\]"
    }

    It 'the remediation text for the cleanup is scoped to the licenses each assessment names' {
        $package = (Get-TtPlan -Seat (Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY')).Mine[0]
        $package | Add-Member -NotePropertyName DisplayEvidence -NotePropertyValue ([pscustomobject]@{ ExchangeVerified = $true; Counts = $null }) -Force
        $text = Get-LoaRemediationText -Package $package -Track Savings
        $text.Status | Should -Not -Be 'Fallback'
        ($text.Actions -join ' ') | Should -Match 'Remove only the licenses named in each viral/exploratory assessment\. Keep a Teams trial that a Teams Trial Transition review names\.'
    }

    It 'the reviewed short text says what to check, not the generic line for a held card' {
        $seat = Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY'
        $evidence = New-LoaPresentationEvidence -Inventory $seat.Inv -Tenant $seat.Tenant
        $finding = Get-LoaFindingText -Context $seat.Ctx -Recommendation $seat.Review[0] -Ordinal 1 -Row (Get-TtPlan -Seat $seat).Row -ReportPeriod 'D90' -Evidence $evidence
        $finding.Supported | Should -BeTrue
        $finding.Summary | Should -BeExactly 'Verify or assign a license with Teams before considering removal of the Teams trial. Check which license provides OneDrive and SharePoint.'
    }

    It 'the executive summary counts the review on a line of its own, in the table and the text' {
        Import-Module "$script:ttRoot\modules\SummaryEngine.psm1" -Force
        $review = (Get-TtPlan -Seat (Invoke-TtSeat -Skus 'Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY')).Row
        $safe = (Get-TtPlan -Seat (Invoke-TtSeat -Skus 'SPE_E3', 'TEAMS_EXPLORATORY')).Row
        $second = $safe.PSObject.Copy()
        $safe.'User Principal Name' = 'second@contoso.com'; $second.'User Principal Name' = 'third@contoso.com'
        $rows = [PSCustomObject[]]@($review, $safe, $second)
        $inventory = @{ FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); LkpSubscription = @{} }
        $summary = @(Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $inventory -SubscribedSkus @())
        "$(@($summary | Where-Object { $_.Category -like 'Teams Trial Transition*' }).Users)" | Should -BeExactly '1'
        "$(@($summary | Where-Object { $_.Category -like 'Viral/Exploratory SKU*' }).Users)" | Should -BeExactly '2'
        $folder = Join-Path $TestDrive "sum-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $file = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261219_000000' -SkuInventoryData $inventory 6> $null
        $body = Get-Content -LiteralPath $file -Raw -Encoding UTF8
        $body | Should -Match 'Teams trial transition\s*: 1 <- .*absent or not established'
        $body | Should -Match 'Viral/exploratory cleanup\s*: 2 '
    }
}
