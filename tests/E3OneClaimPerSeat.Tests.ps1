using module ..\modules\Classes.psm1

# One claim per Office 365 E3 license (owner decision 2026-12-19, register item 4 of docs/open-polish-and-follow-ups-2026-12-19.md).
#
# THE DEFECT. 085-SuiteInversion books folding an Office 365 E3 and its add-ons into one Office 365 E5. 190-Arbitrage's Office 365 E3 to E1 arm booked a downgrade of
# the same license beside it, and OutputWriter sums every Tier 2 card: EUR 58.68 + EUR 226.56 = EUR 285.24 on one license that can take only one of the two routes.
# 255-E3ToE1Downgrade (the 45 to 50 GB band) already stood down beside the booked consolidation.
#
# THE RULE. The booked consolidation keeps the license, also where the downgrade would save more. 190's arm stands down only where ONE earlier SUITE_INVERSION card both
# books money and names this ENTERPRISEPACK. 271-NeverActivated, which would name Office 365 E1 once no downgrade card books, has its own closing beside a booked
# consolidation of a license it matched, unless its telephone, Exchange DLP or Copilot hold answers first: no smaller plan, no removal note, no remediation package.
#
# CONTROLS vs REGRESSIONS. A test marked (control) passes on master e97a935, before this change; every other test fails there. Every seat goes through the real
# Build-UserContext on synthetic contoso data; the chain tests run the whole scenario set in its real order and the real Build-UserRow.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
    $script:ocRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:ocOldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
    $script:ocNow = [datetime]::new(2026, 11, 21, 0, 0, 0, [System.DateTimeKind]::Utc)
    $script:ocSku = Initialize-SkuData -ScriptRoot $script:ocRoot -WarningAction SilentlyContinue 6>$null
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    $script:ocActions = Import-RemediationActions -Path (Join-Path $script:ocRoot 'remediation\RemediationActions.json')
    $script:ocScenarios = @(Import-Scenarios -Path (Join-Path $script:ocRoot 'scenarios'))
    if ($script:ocScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:ocScenarios.Count)" }
    $script:ocMoney = 'Estimated Annual Savings (EUR)'
    $script:ocRuns = @{}
    # The collision stack of the register: Office 365 E3 with Teams Phone and Power BI Pro, both of which Office 365 E5 includes.
    $script:ocStack = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO')
    $script:ocXref = "A separate E5 consolidation option appears in this assessment -- that option and this downgrade are alternative directions for this account's suite licensing, not additive actions."

    # A person at work who opens Office on the web only: mail sent and read, Teams chats and meetings, no desktop app in the apps report.
    function script:New-OcSeat {
        param(
            [Parameter(Mandatory)][string[]]$Skus,
            [int]$MailboxMb = 10,
            [switch]$Hold,
            [switch]$TeamsDesktop,
            [ValidateSet('Enterprise', 'Business')][string]$Family = 'Enterprise',
            # The account's row of the Copilot usage report; none by default (the loaded report has no row for it).
            $Copilot
        )
        $upn = 'seat@contoso.com'
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
        $exo = @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
        $inventory = @{
            LkpUserObj = @{}; UserLicenseMap = @{}; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpRecipientType = @{}; RecipientSweepLoaded = $true; LkpArchiveSizeMB = @{}; LkpCrossPremisesArchive = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $inventory.LkpUserObj[$upn] = [pscustomobject]@{ DisplayName = $upn; Department = 'Sales'; UserType = 'Member'; AccountEnabled = $true; CreatedDateTime = '2020-01-15T00:00:00Z' }
        $inventory.UserLicenseMap[$upn] = ($Skus -join '; ')
        $inventory.UserDisabledPlansMap[$upn] = @()
        $inventory.LkpMailboxType[$upn] = 'UserMailbox'
        if ($Hold) { $inventory.LkpLitigationHold[$upn] = $true }
        $signIn = $script:ocNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $inventory.LkpSignIn[$upn] = @{ lastSignInDateTime = $signIn; lastNonInteractiveSignInDateTime = $signIn }
        $lookups = @{ ActiveUser = @{}; M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{} }
        $lookups.ActiveUser[$upn] = [pscustomobject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' }
        $lookups.Email[$upn] = [pscustomobject]@{ 'Send Count' = 40; 'Receive Count' = 300; 'Read Count' = 200 }
        $lookups.Teams[$upn] = [pscustomobject]@{ 'Team Chat Message Count' = 30; 'Private Chat Message Count' = 20; 'Call Count' = 0; 'Meeting Count' = 5; 'Meetings Organized Count' = 0 }
        $lookups.M365App[$upn] = [pscustomobject]@{ 'Word (Web)' = 'Yes'; 'Excel (Web)' = 'Yes'; 'Outlook (Web)' = 'Yes' }
        $lookups.Mailbox[$upn] = [pscustomobject]@{ 'Storage Used (Byte)' = ([int64]$MailboxMb * 1MB); 'Item Count' = 10; 'Has Archive' = 'False' }
        if ($TeamsDesktop) { $lookups.TeamsDevice[$upn] = [pscustomobject]@{ 'Used Windows' = 'Yes' } }
        if ($Copilot) { $lookups.CopilotUsage[$upn] = $Copilot }
        $available = [System.Collections.Generic.List[string]]::new()
        foreach ($token in @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData', 'PstnData')) { $available.Add($token) }
        $tenant = @{
            SkuData = $script:ocSku; ReportPeriod = 'D90'; InactiveSignInDays = 90; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 10
            UserDisabledPlansMap = $inventory.UserDisabledPlansMap; Lookups = $lookups; ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true
            TenantFamily = $Family; ManagedDevicesLoaded = $true; ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            PstnCallProfile = @{ $upn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            PstnDataComplete = $true; PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true; PstnWindowDays = 90
            E1ToBasicEligible = ($Family -eq 'Business'); E3ToBpEligible = ($Family -eq 'Business'); AppsEntToBizEligible = ($Family -eq 'Business')
        }
        $tenant.AvailableData = [string[]]$available.ToArray()
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inventory -EntraData $entra -ExoData $exo -SkuData $script:ocSku -Thresholds $thresholds -Now $script:ocNow
        if ($null -eq $ctx) { throw "Build-UserContext returned no context for $upn" }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MdoCoverageNonBuiltIn = $false
        # The seat is what the tests say it is, or the run stops here.
        if ($ctx.UsesDesktop -or -not $ctx.UsesWeb) { throw 'the seat is not a web-only Office user' }
        if ([bool]$ctx.IsLitigationHold -ne [bool]$Hold) { throw "the seat's hold is not $([bool]$Hold)" }
        return @{ Ctx = $ctx; Tenant = $tenant; Inventory = $inventory }
    }
    # The whole scenario set in its real order, then the real row. A scenario that threw would read as "no card".
    function script:Get-OcRun {
        param([string]$Key, [hashtable]$Spec)
        if (-not $script:ocRuns.ContainsKey($Key)) {
            $seat = New-OcSeat @Spec
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:ocScenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat, which would read as no card' }
            $row = Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $seat.Inventory
            $script:ocRuns[$Key] = @{ Seat = $seat; Recs = $recs; Row = $row }
        }
        return $script:ocRuns[$Key]
    }
    function script:Get-OcCards {
        param($Run, [string]$Tag)
        return @($Run.Recs | Where-Object { $_.Tag -eq $Tag })
    }
    # The row's money: present and a [decimal] before its value (a cast of a blank cell reads 0 and would pass a zero check).
    function script:Assert-OcRowMoney {
        param($Row, [decimal]$Amount)
        $Row.PSObject.Properties[$script:ocMoney] | Should -Not -BeNullOrEmpty
        $Row.$($script:ocMoney) | Should -BeOfType ([decimal])
        $Row.$($script:ocMoney) | Should -Be $Amount -Because "the row books '$($Row.'Savings Breakdown')'"
    }
    # One scenario's own Evaluate beside hand-built earlier cards (the engine's shape: tag -> list of cards).
    function script:Invoke-OcScenario {
        param([string]$File, $Seat, [object[]]$Prior = @())
        $def = & (Join-Path $script:ocRoot "scenarios\$File")
        $priorResults = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($rec in $Prior) {
            if (-not $priorResults.ContainsKey($rec.Tag)) { $priorResults[$rec.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $priorResults[$rec.Tag].Add($rec)
        }
        return @(& $def.Evaluate $Seat.Ctx $priorResults $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    function script:New-OcPrior {
        param([string]$Tag, [decimal]$Savings, [string[]]$Flagged = @())
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Confidence = 'High'; $rec.Text = 'prior'
        if ($Flagged.Count -gt 0) { $rec.Metadata = @{ FlaggedSkus = [string[]]$Flagged } }
        return $rec
    }
    function script:Get-OcPackages {
        param($Rows)
        $csvRows = @($Rows | ConvertTo-Csv | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csvRows -ActionData $script:ocActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:ocSku
        return @(foreach ($phase in @($plan.Phases)) { foreach ($package in @($phase.Packages)) { $package } })
    }
}

AfterAll {
    if ($script:ocOldCulture) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:ocOldCulture }
}

Describe 'E1 -- one Office 365 E3 license books the consolidation once, never the downgrade beside it' {
    It 'the supplied example: the row books EUR 58.68 where master booked 58.68 + 226.56 = 285.24' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        $inversion = @(Get-OcCards $run 'SUITE_INVERSION')
        $inversion.Count | Should -Be 1
        $inversion[0].Savings | Should -BeOfType ([decimal])
        $inversion[0].Savings | Should -Be (58.68d)
        @(Get-OcCards $run 'E3_TO_E1').Count | Should -Be 0 -Because 'the consolidation already uses this Office 365 E3'
        Assert-OcRowMoney $run.Row (58.68d)
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'SUITE_INVERSION=58.68'
    }
    It 'the downgrade it gives up is the larger figure: 190 alone books EUR 226.56 on this seat (control)' {
        $seat = (Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }).Seat
        $alone = @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat | Where-Object Tag -eq 'E3_TO_E1')
        $alone.Count | Should -Be 1
        $alone[0].Savings | Should -BeOfType ([decimal])
        $alone[0].Savings | Should -Be (226.56d)
        $alone[0].Savings | Should -BeGreaterThan 58.68d -Because 'the rule keeps the booked consolidation and does not pick the larger amount'
    }
    It '190 stands down beside the card 085 really wrote for this seat' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        $real085 = @(Get-OcCards $run 'SUITE_INVERSION')[0]
        @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $run.Seat -Prior @($real085) | Where-Object Tag -eq 'E3_TO_E1').Count | Should -Be 0
    }
    It 'no card on the seat puts Office 365 E1 forward: 190, 255 and 256 are all silent' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        @($run.Recs | Where-Object { $_.Tag -in @('E3_TO_E1', 'EXO_ONLY_DOWNGRADE', 'E3_TO_BP', 'E1_TO_BASIC') }).Count | Should -Be 0
        @($run.Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object Tag) | Should -Be @('SUITE_INVERSION')
    }
}

Describe 'E2 -- the consolidation keeps its target, its add-ons and its claim' {
    It 'names Office 365 E5 and stamps the suite and both add-ons (control)' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        $inversion = @(Get-OcCards $run 'SUITE_INVERSION')[0]
        $inversion.Text | Should -Match 'consolidating to a single Office 365 E5 license'
        $inversion.Confidence | Should -BeExactly 'High'
        $inversion.Tier | Should -Be 2
        @([string[]]$inversion.Metadata['FlaggedSkus'] | Sort-Object) | Should -Be @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO')
    }
    It 'the 45 to 50 GB band, owned by 255, books the consolidation alone as well (control)' {
        $run = Get-OcRun -Key 'collision46gb' -Spec @{ Skus = $script:ocStack; MailboxMb = 46000 }
        @(Get-OcCards $run 'SUITE_INVERSION')[0].Savings | Should -Be (58.68d)
        @(Get-OcCards $run 'E3_TO_E1').Count | Should -Be 0
        Assert-OcRowMoney $run.Row (58.68d)
    }
}

Describe 'E3 -- a consolidation that books nothing is no claim' {
    It '<Name>: 190 still books EUR 226.56 and says the two are alternatives (control)' -ForEach @(
        @{ Name = 'E5_CONSOLIDATION at EUR 0, no stamp'; Tag = 'E5_CONSOLIDATION'; Savings = 0; Flagged = @() }
        @{ Name = 'E5_CONSOLIDATION at EUR 0 naming this license'; Tag = 'E5_CONSOLIDATION'; Savings = 0; Flagged = @('ENTERPRISEPACK') }
        @{ Name = 'E5_CONSOLIDATION with a figure naming this license (085 never writes one)'; Tag = 'E5_CONSOLIDATION'; Savings = 50; Flagged = @('ENTERPRISEPACK') }
        @{ Name = 'SUITE_INVERSION at EUR 0 naming this license'; Tag = 'SUITE_INVERSION'; Savings = 0; Flagged = @('ENTERPRISEPACK', 'MCOEV') }
    ) {
        $seat = (Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }).Seat
        $cards = @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat -Prior @(New-OcPrior -Tag $Tag -Savings $Savings -Flagged $Flagged) | Where-Object Tag -eq 'E3_TO_E1')
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -BeOfType ([decimal])
        $cards[0].Savings | Should -Be (226.56d)
        $cards[0].Text | Should -BeLike "*$($script:ocXref)*"
    }
}

Describe 'E4 -- only one card that both books and names this Office 365 E3 is a claim' {
    It '<Name>: 190 still books EUR 226.56 (control)' -ForEach @(
        @{ Name = 'a booked consolidation that names only an add-on'; Prior = @(@{ S = 58.68; F = @('MCOEV', 'POWER_BI_PRO') }) }
        @{ Name = 'a booked consolidation that names another suite'; Prior = @(@{ S = 58.68; F = @('SPE_E3', 'MCOEV') }) }
        @{ Name = 'a booked consolidation with no stamp at all'; Prior = @(@{ S = 58.68; F = @() }) }
        @{ Name = 'a booked card naming an add-on beside a EUR 0 card naming this license'; Prior = @(@{ S = 58.68; F = @('MCOEV') }, @{ S = 0; F = @('ENTERPRISEPACK') }) }
    ) {
        $seat = (Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }).Seat
        $priors = @(foreach ($p in $Prior) { New-OcPrior -Tag 'SUITE_INVERSION' -Savings ([decimal]$p.S) -Flagged ([string[]]$p.F) })
        $cards = @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat -Prior $priors | Where-Object Tag -eq 'E3_TO_E1')
        $cards.Count | Should -Be 1 -Because $Name
        $cards[0].Savings | Should -Be (226.56d)
    }
    It 'the claim: a booked consolidation that names this license withdraws the card' {
        $seat = (Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }).Seat
        $prior = New-OcPrior -Tag 'SUITE_INVERSION' -Savings 0.01 -Flagged @('MCOEV', 'ENTERPRISEPACK')
        @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat -Prior @($prior) | Where-Object Tag -eq 'E3_TO_E1').Count | Should -Be 0
    }
}

Describe 'E5 -- without the collision nothing moves, and the other arms of 190 stay' {
    It 'Office 365 E3 alone: the downgrade books EUR 226.56 on the row (control)' {
        # Teams on the desktop: without it 080 books its frontline move on a bare Office 365 E3 and this arm defers to that.
        $run = Get-OcRun -Key 'e3alone' -Spec @{ Skus = @('ENTERPRISEPACK'); TeamsDesktop = $true }
        @(Get-OcCards $run 'SUITE_INVERSION').Count | Should -Be 0
        $cards = @(Get-OcCards $run 'E3_TO_E1')
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be (226.56d)
        @([string[]]$cards[0].Metadata['FlaggedSkus']) | Should -Be @('ENTERPRISEPACK')
        Assert-OcRowMoney $run.Row (226.56d)
    }
    It 'a mailbox on hold gets no downgrade card, with or without a consolidation (control)' {
        $seat = New-OcSeat -Skus @('ENTERPRISEPACK') -Hold
        @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat | Where-Object Tag -eq 'E3_TO_E1').Count | Should -Be 0
    }
    It 'the apps arm of 190 still books beside a consolidation that claims the Office 365 E3' {
        $seat = New-OcSeat -Skus @('ENTERPRISEPACK', 'OFFICESUBSCRIPTION') -Family Business
        $before = @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat)
        @($before | Where-Object Tag -eq 'E3_TO_E1').Count | Should -Be 1 -Because 'the seat reaches both arms without a claim'
        $appsBefore = @($before | Where-Object Tag -eq 'APPS_ARBITRAGE')
        $appsBefore.Count | Should -Be 1
        $appsBefore[0].Savings | Should -BeGreaterThan 0
        $after = @(Invoke-OcScenario -File '190-Arbitrage.ps1' -Seat $seat -Prior @(New-OcPrior -Tag 'SUITE_INVERSION' -Savings 58.68 -Flagged @('ENTERPRISEPACK', 'MCOEV')))
        @($after | Where-Object Tag -eq 'E3_TO_E1').Count | Should -Be 0
        $appsAfter = @($after | Where-Object Tag -eq 'APPS_ARBITRAGE')
        $appsAfter.Count | Should -Be 1
        $appsAfter[0].Savings | Should -Be $appsBefore[0].Savings
    }
}

Describe 'E6 -- the row, the exported row and the remediation plan agree on one action for the license' {
    It 'the plan files the account under the consolidation with EUR 58.68 and holds no E3 to E1 package' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        $packages = @(Get-OcPackages @($run.Row))
        $earning = @($packages | Where-Object { $_.SavingsEUR -gt 0 })
        $earning.Count | Should -Be 1 -Because "got: $(($packages | ForEach-Object { "$($_.Action)=$($_.SavingsEUR)" }) -join ' | ')"
        $earning[0].Action | Should -BeExactly $script:ocActions.Actions['SUITE_INVERSION'].Action
        $earning[0].SavingsEUR | Should -Be (58.68d)
        @($packages | Where-Object { $_.Action -eq $script:ocActions.Actions['E3_TO_E1'].Action }).Count | Should -Be 0
    }
    It 'the exported row carries the same amount and one earning tag' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        $csv = @($run.Row | ConvertTo-Csv | ConvertFrom-Csv)[0]
        $csv.$($script:ocMoney) | Should -BeExactly '58.68'
        $csv.'Savings Breakdown' | Should -BeExactly 'SUITE_INVERSION=58.68'
        "$($csv.'All Tags')" | Should -Not -Match 'E3_TO_E1'
    }
    It 'an independent card beside the consolidation still books: Entra ID P2 adds EUR 32.76, the row stays under the account cost' {
        $run = Get-OcRun -Key 'collisionP2' -Spec @{ Skus = ($script:ocStack + 'AAD_PREMIUM_P2') }
        @(Get-OcCards $run 'E3_TO_E1').Count | Should -Be 0
        @(Get-OcCards $run 'ENTRA_P2_DOWNGRADE')[0].Savings | Should -Be (32.76d)
        Assert-OcRowMoney $run.Row (91.44d)
        "$($run.Row.'Savings Breakdown')" | Should -BeExactly 'SUITE_INVERSION=58.68;ENTRA_P2_DOWNGRADE=32.76'
        $run.Row.$($script:ocMoney) | Should -BeLessThan $run.Seat.Ctx.AnnualCost
    }
    It 'no card left on the seat still tells the reader a downgrade is an alternative to the consolidation' {
        $run = Get-OcRun -Key 'collision' -Spec @{ Skus = $script:ocStack }
        @($run.Recs | Where-Object { $_.Text -like "*alternative directions*" }).Count | Should -Be 0
    }
}

Describe '271 -- beside a booked consolidation of the license it matched, the never-activated card names no smaller plan' {
    BeforeAll {
        # Teams on the desktop keeps 080 away (its EUR 0 card would withdraw 271); no Teams Phone, so the telephone question does not answer first.
        $script:ocNaSpec = @{ Skus = @('ENTERPRISEPACK', 'POWER_BI_PRO', 'THREAT_INTELLIGENCE', 'MCOMEETADV'); TeamsDesktop = $true }
        $script:ocNaOwn = 'A consolidation of this suite and its add-ons into one E5 license is assessed separately'
        function script:Get-OcNa {
            param($Seat, [object[]]$Prior)
            $na = @(Invoke-OcScenario -File '271-NeverActivated.ps1' -Seat $Seat -Prior $Prior | Where-Object Tag -eq 'NEVER_ACTIVATED')
            $na.Count | Should -Be 1
            return $na[0]
        }
    }
    It 'full chain: the consolidation books EUR 33.60 alone; 271 says so, names no plan and stays out of the packages' {
        $run = Get-OcRun -Key 'na' -Spec $script:ocNaSpec
        @(Get-OcCards $run 'SUITE_INVERSION')[0].Savings | Should -Be (33.6d)
        @(Get-OcCards $run 'E3_TO_E1').Count | Should -Be 0
        Assert-OcRowMoney $run.Row (33.6d)
        $na = @(Get-OcCards $run 'NEVER_ACTIVATED')
        $na.Count | Should -Be 1
        $na[0].Savings | Should -Be 0
        $na[0].Text | Should -BeLike "*$script:ocNaOwn on this user's card, so no smaller plan is named here. The no-activation evidence above is a separate observation -- consider it when reviewing that consolidation.*"
        $na[0].Text | Should -Not -Match 'supports that assessment'
        $na[0].Text | Should -Not -Match 'Right-size candidates'
        $na[0].Text | Should -Not -Match 'Office 365 E1|Business Basic'
        $na[0].Metadata['RemediationIneligible'] | Should -BeTrue
        # The plan files an account under one action, the one that earns: here the consolidation. (So no never-activated package
        # can stand beside it with or without the flag; the flag is what keeps the card out where nothing else earns.)
        $packages = @(Get-OcPackages @($run.Row))
        $packages.Count | Should -Be 1
        $packages[0].Action | Should -BeExactly $script:ocActions.Actions['SUITE_INVERSION'].Action
    }
    It 'a measured assignment age: the consolidation closing stays at Medium, as the candidate list does' {
        $seat = New-OcSeat @script:ocNaSpec
        $seat.Ctx.LastLicenseChange = $script:ocNow.AddDays(-200).ToString('yyyy-MM-ddTHH:mm:ssZ')
        (Get-OcNa -Seat $seat -Prior @()).Confidence | Should -BeExactly 'Medium'
        $beside = Get-OcNa -Seat $seat -Prior @(New-OcPrior -Tag 'SUITE_INVERSION' -Savings 33.6 -Flagged @('ENTERPRISEPACK'))
        $beside.Text | Should -BeLike "*$script:ocNaOwn*"
        $beside.Confidence | Should -BeExactly 'Medium'
    }
    It 'the <Name> hold answers first, also beside the consolidation (control)' -ForEach @(
        @{ Name = 'Exchange DLP'; Says = 'is named: neither carries the Exchange data loss prevention right' }
        @{ Name = 'Copilot-use'; Says = 'is named until that use is reviewed: neither has desktop apps' }
    ) {
        $seat = if ($Name -eq 'Exchange DLP') {
            $unread = New-OcSeat @script:ocNaSpec
            # The Exchange DLP policies were not read on this run: the move is held until they are.
            $unread.Tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $false; DlpReadState = 'Failed'; DlpPolicies = @() }
            $unread
        } else {
            # PowerPoint with Copilot a week before the report date, and no PowerPoint use on the web or a phone.
            $row = [pscustomobject]@{
                'Report Refresh Date' = '2026-11-20'; 'User Principal Name' = 'seat@contoso.com'; 'Report Period' = '90'
                'Last Activity Date' = '2026-11-13'; 'PowerPoint Copilot Last Activity Date' = '2026-11-13'
            }
            New-OcSeat @script:ocNaSpec -Copilot $row
        }
        foreach ($prior in @(, @()), @(, @(New-OcPrior -Tag 'SUITE_INVERSION' -Savings 33.6 -Flagged @('ENTERPRISEPACK')))) {
            $na = Get-OcNa -Seat $seat -Prior $prior[0]
            $na.Text | Should -Match $Says
            $na.Text | Should -Not -BeLike "*$script:ocNaOwn*"
            $na.Metadata['RemediationIneligible'] | Should -BeTrue
        }
    }
    It 'no claim on the matched license keeps the candidate list: <Name> (control)' -ForEach @(
        @{ Name = 'a consolidation that books nothing'; Priors = @(@{ Tag = 'SUITE_INVERSION'; Savings = 0; Flagged = @('ENTERPRISEPACK') }) }
        @{ Name = 'E5_CONSOLIDATION'; Priors = @(@{ Tag = 'E5_CONSOLIDATION'; Savings = 0; Flagged = @() }) }
        @{ Name = 'a booked consolidation naming only an add-on'; Priors = @(@{ Tag = 'SUITE_INVERSION'; Savings = 33.6; Flagged = @('POWER_BI_PRO') }) }
        @{ Name = 'a booked consolidation of another suite'; Priors = @(@{ Tag = 'SUITE_INVERSION'; Savings = 33.6; Flagged = @('SPE_E3', 'POWER_BI_PRO') }) }
        @{ Name = 'booked on one card, named on another at EUR 0'; Priors = @(@{ Tag = 'SUITE_INVERSION'; Savings = 33.6; Flagged = @('POWER_BI_PRO') }, @{ Tag = 'SUITE_INVERSION'; Savings = 0; Flagged = @('ENTERPRISEPACK') }) }
    ) {
        $seat = (Get-OcRun -Key 'na' -Spec $script:ocNaSpec).Seat
        $prior = @($Priors | ForEach-Object { New-OcPrior -Tag $_.Tag -Savings $_.Savings -Flagged $_.Flagged })
        $na = Get-OcNa -Seat $seat -Prior $prior
        $na.Text | Should -Match 'Right-size candidates, if desktop apps are not needed: Office 365 E1'
        $na.Text | Should -Not -BeLike "*$script:ocNaOwn*"
        $na.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'a Business Basic already held: no removal of the same license is put beside the consolidation' {
        $seat = New-OcSeat -Skus @('ENTERPRISEPACK', 'POWER_BI_PRO', 'THREAT_INTELLIGENCE', 'MCOMEETADV', 'O365_BUSINESS_ESSENTIALS') -TeamsDesktop
        # An assignment old enough to measure, or the removal figure is withheld on every path and the check below proves nothing.
        $seat.Ctx.LastLicenseChange = $script:ocNow.AddDays(-200).ToString('yyyy-MM-ddTHH:mm:ssZ')
        # Control, no earlier card: the candidate list ends with the removal of the desktop-bearing seat and its figure.
        $alone = Get-OcNa -Seat $seat -Prior @()
        $alone.Text | Should -Match 'removing this desktop-bearing seat'
        $alone.Text | Should -Match 'would free'
        $claim = New-OcPrior -Tag 'SUITE_INVERSION' -Savings 33.6 -Flagged @('POWER_BI_PRO', 'THREAT_INTELLIGENCE', 'MCOMEETADV', 'ENTERPRISEPACK')
        $beside = Get-OcNa -Seat $seat -Prior @($claim)
        $beside.Text | Should -BeLike "*$script:ocNaOwn*"
        $beside.Text | Should -Not -Match 'removing this desktop-bearing seat|would free|Right-size candidates'
        $beside.Metadata['RemediationIneligible'] | Should -BeTrue
        # Another card's booked smaller plan beside the claim does not bring the removal note back.
        $both = Get-OcNa -Seat $seat -Prior @($claim, (New-OcPrior -Tag 'EXO_ONLY_DOWNGRADE' -Savings 100 -Flagged @('O365_BUSINESS_ESSENTIALS')))
        $both.Text | Should -BeLike "*$script:ocNaOwn*"
        $both.Text | Should -Not -Match 'removing this desktop-bearing seat|would free|supports that assessment'
        $both.Metadata['RemediationIneligible'] | Should -BeTrue
    }
    It 'another card that booked a smaller plan, no consolidation: the prior-target closing and an eligible card (control)' {
        $seat = (Get-OcRun -Key 'na' -Spec $script:ocNaSpec).Seat
        $na = Get-OcNa -Seat $seat -Prior @(New-OcPrior -Tag 'EXO_ONLY_DOWNGRADE' -Savings 100 -Flagged @('ENTERPRISEPACK'))
        $na.Text | Should -BeLike "*A specific right-size target for this user is assessed separately on this user's card*"
        $na.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
    }
    It 'the telephone question answers first: Teams Phone held, the consolidation closing is not used (control)' {
        $run = Get-OcRun -Key 'collisionDesk' -Spec @{ Skus = $script:ocStack; TeamsDesktop = $true }
        $na = @(Get-OcCards $run 'NEVER_ACTIVATED')
        $na.Count | Should -Be 1
        $na[0].Text | Should -Match 'is named while the telephone service is open'
        $na[0].Text | Should -Not -BeLike "*$script:ocNaOwn*"
        $na[0].Metadata['RemediationIneligible'] | Should -BeTrue
    }
}
