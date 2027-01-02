using module ..\modules\Classes.psm1

# Licenses that had a name and a price and that no card read (register items 23, 25 and a part of 11).
#
# THE DEFECT. Six departmental licenses (Visio Plan 1 and 2, Project Plan 1 and 3, Power BI Pro, Power BI Premium Per User) and the two Teams Essentials licenses were in
# no detection list. An idle one booked nothing, a duplicate beside a suite was not seen, and the Power BI cards answered "unknown" for the account.
#
# THE RULE. Microsoft Learn's licensing reference gives each departmental license the service plans of a commercial license (its twin), so a card takes the twin's branch
# and keeps the HELD part number for the price, the name, the group note, the grace clock and the FlaggedSkus stamp. Teams Essentials goes to check 31 (091): the
# Microsoft Entra identity edition has the plans 091's wording names, the other edition has a Teams plan only and gets its own wording.
#
# HOW. The twin tests run the whole scenario set on two accounts that differ in one license and compare every card. A test marked (control) also passes on
# master eafa256 except its row "Plan 1 of Planner and Project", and so do the Microsoft Entra row of the calendar test and the commercial row of the report sentence;
# every other test fails there. Synthetic contoso data only.

$ulTwins = @(
    @{ Dept = 'VISIO_PLAN2_DEPT'; Twin = 'VISIOCLIENT' }
    @{ Dept = 'VISIO_PLAN1_DEPT'; Twin = 'VISIOONLINE_PLAN1' }
    @{ Dept = 'PROJECT_PLAN3_DEPT'; Twin = 'PROJECTPROFESSIONAL' }
    @{ Dept = 'PROJECT_PLAN1_DEPT'; Twin = 'PROJECT_P1' }
    @{ Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO' }
    @{ Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER' }
)
$ulMail = ' User is active elsewhere: 120 emails.'
$ulPbiLead = 'Add-on license assigned but no app/SharePoint activity detected. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.'
# 095 on a quiet account: the arm, the figure at the license's own list price, and the whole text ({e:N} is a euro amount).
$ulIdle = @(
    @{ Sku = 'VISIO_PLAN2_DEPT'; Booked = 104.40d; Cost = 156.00d; Window = 30
       Text = "Add-on license assigned but no Visio desktop activation detected. Option 1: downgrade to Visio Plan 1 ({e:4.30}/mo), which keeps the licensed web app -- saves {e:104.40}/yr. Option 2: remove entirely ({e:156.00}/yr)*" }
    @{ Sku = 'PROJECT_PLAN3_DEPT'; Booked = 202.32d; Cost = 312.00d; Window = 30
       Text = "Add-on license assigned but no Project desktop activation detected. Option 1: downgrade to Planner Plan 1 ({e:9.14}/mo), which keeps basic web-based task updates but drops full Project Online access and Roadmap editing -- saves {e:202.32}/yr. Option 2: remove entirely ({e:312.00}/yr)*" }
    @{ Sku = 'VISIO_PLAN1_DEPT'; Booked = 51.60d; Cost = 51.60d; Window = 90
       Text = "Add-on license assigned but no app/SharePoint activity detected. Visio web app usage is not captured by the reports this tool collects -- verify before removing.$ulMail Annual cost: {e:51.60}." }
    @{ Sku = 'PROJECT_PLAN1_DEPT'; Booked = 104.40d; Cost = 104.40d; Window = 90
       Text = "Add-on license assigned but no app/SharePoint activity detected. Planner and Project web app usage is not captured by the reports this tool collects -- verify before removing.$ulMail Annual cost: {e:104.40}." }
    # The commercial license of the same plan (owner decision 76): booked at Review like the departmental one, at its own price.
    @{ Sku = 'PROJECT_P1'; Booked = 109.68d; Cost = 109.68d; Window = 90
       Text = "Add-on license assigned but no app/SharePoint activity detected. Planner and Project web app usage is not captured by the reports this tool collects -- verify before removing.$ulMail Annual cost: {e:109.68}." }
    @{ Sku = 'POWER_BI_PRO_DEPT'; Booked = 145.20d; Cost = 145.20d; Window = 90; Text = "$ulPbiLead$ulMail Annual cost: {e:145.20}." }
    @{ Sku = 'PBI_PREMIUM_PER_USER_DEPT'; Booked = 249.60d; Cost = 249.60d; Window = 90; Text = "$ulPbiLead$ulMail Annual cost: {e:249.60}." }
)
# Whole-chain twins. Only the four licenses whose price equals the twin's price: there every card must be the twin's card, the license name and the stamp aside.
# Expect is a tag the COMMERCIAL account must raise with the twin in its stamp or its figure, so that no row compares two empty lists.
$ulChain = @(
    @{ Name = 'Visio Plan 2, idle'; Dept = 'VISIO_PLAN2_DEPT'; Twin = 'VISIOCLIENT'; With = @('SPE_E3'); Seat = @{}; Expect = 'INACTIVE_ADDON' }
    @{ Name = 'Visio Plan 2 beside Visio Plan 1'; Dept = 'VISIO_PLAN2_DEPT'; Twin = 'VISIOCLIENT'; With = @('SPE_E3', 'VISIOONLINE_PLAN1'); Seat = @{}; Expect = 'INACTIVE_ADDON' }
    @{ Name = 'Visio Plan 2 on a shared mailbox'; Dept = 'VISIO_PLAN2_DEPT'; Twin = 'VISIOCLIENT'; With = @('EXCHANGESTANDARD'); Seat = @{ Shared = $true; Hold = $true }; Expect = 'NON_HUMAN_ADDON' }
    @{ Name = 'Visio Plan 1 beside Visio Plan 2, idle'; Dept = 'VISIO_PLAN1_DEPT'; Twin = 'VISIOONLINE_PLAN1'; With = @('SPE_E3', 'VISIOCLIENT'); Seat = @{}; Expect = 'INACTIVE_ADDON' }
    @{ Name = 'Visio Plan 1 beside a suite with the web app'; Dept = 'VISIO_PLAN1_DEPT'; Twin = 'VISIOONLINE_PLAN1'; With = @('SPE_E3'); Seat = @{ Desktop = $true }; Expect = 'VISIO_SEEDED' }
    @{ Name = 'Visio Plan 1 on a shared mailbox'; Dept = 'VISIO_PLAN1_DEPT'; Twin = 'VISIOONLINE_PLAN1'; With = @('EXCHANGESTANDARD'); Seat = @{ Shared = $true; Hold = $true }; Expect = 'NON_HUMAN_ADDON' }
    @{ Name = 'Power BI Pro beside Microsoft 365 E5'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E5'); Seat = @{ Desktop = $true }; Expect = 'DUPLICATE' }
    @{ Name = 'Power BI Pro, no activity log'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{}; Expect = 'INACTIVE_ADDON' }
    @{ Name = 'Power BI Pro beside Premium capacity'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Capacity = $true }; Expect = 'PBI_REVIEW' }
    @{ Name = 'Power BI Pro, no event in the log'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero' }; Expect = 'PBI_SHELFWARE' }
    @{ Name = 'Power BI Pro, recently assigned'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero'; Age = 5 }; Expect = 'PBI_SHELFWARE' }
    @{ Name = 'Power BI Pro, views on a qualifying capacity'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'viewF64' }; Expect = 'PBI_VIEWER_FREE' }
    @{ Name = 'Power BI Pro, content in a Premium Per User workspace'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'viewPpu' }; Expect = 'PBI_PPU_ACCESS_REVIEW' }
    @{ Name = 'Power BI Pro on a shared mailbox'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('EXCHANGESTANDARD'); Seat = @{ Shared = $true; Hold = $true }; Expect = 'NON_HUMAN_ADDON' }
    @{ Name = 'Power BI Pro beside Premium Per User, in use'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Seat = @{ Desktop = $true }; Expect = 'PBI_OVERLAP' }
    @{ Name = 'Power BI Pro beside Premium Per User, no event'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Seat = @{ Desktop = $true; Log = 'zero' }; Expect = 'PBI_PPU_SHELFWARE' }
    @{ Name = 'Power BI Pro beside the Premium Per User add-on, no event'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON'); Seat = @{ Desktop = $true; Log = 'zero' }; Expect = 'PBI_PPU_SHELFWARE' }
    @{ Name = 'Power BI Pro recently assigned beside Premium Per User, no event'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Seat = @{ Desktop = $true; Log = 'zero'; Age = 5 }; Expect = 'PBI_PPU_SHELFWARE' }
    @{ Name = 'Power BI Pro, no event in the log and no app use'; Dept = 'POWER_BI_PRO_DEPT'; Twin = 'POWER_BI_PRO'; With = @('SPE_E3'); Seat = @{ Log = 'zero' }; Expect = 'PBI_SHELFWARE' }
    @{ Name = 'Premium Per User, no event in the log and no app use'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3'); Seat = @{ Log = 'zero' }; Expect = 'PBI_PPU_SHELFWARE' }
    @{ Name = 'Premium Per User, no activity log'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3'); Seat = @{}; Expect = 'INACTIVE_ADDON' }
    @{ Name = 'Premium Per User, no event in the log'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero' }; Expect = 'PBI_PPU_SHELFWARE' }
    @{ Name = 'Premium Per User, shared capacity only'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'viewShared' }; Expect = 'PBI_PPU_TO_PRO' }
    @{ Name = 'Premium Per User beside Microsoft 365 E5'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E5'); Seat = @{ Desktop = $true }; Expect = 'PBI_OVERLAP' }
    @{ Name = 'Premium Per User beside Premium capacity'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Capacity = $true }; Expect = 'PBI_REVIEW' }
    @{ Name = 'Premium Per User beside Power BI Pro, in use'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('SPE_E3', 'POWER_BI_PRO'); Seat = @{ Desktop = $true }; Expect = 'PBI_OVERLAP' }
    @{ Name = 'Premium Per User on a shared mailbox'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; Twin = 'PBI_PREMIUM_PER_USER'; With = @('EXCHANGESTANDARD'); Seat = @{ Shared = $true; Hold = $true }; Expect = 'NON_HUMAN_ADDON' }
)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
    $script:ulRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:ulSku = Initialize-SkuData -ScriptRoot $script:ulRoot -WarningAction SilentlyContinue 6>$null
    $script:ulScenarios = @(Import-Scenarios -Path (Join-Path $script:ulRoot 'scenarios'))
    if ($script:ulScenarios.Count -lt 60) { throw "expected the whole scenario set, found $($script:ulScenarios.Count)" }
    $script:ulUpn = 'testuser@contoso.com'
    $script:ulRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)

    function script:Expand-UlText([string]$Text) {
        return [regex]::Replace($Text, '\{e:([0-9.]+)\}', { param($m) "$([char]0x20AC)$(([decimal]$m.Groups[1].Value).ToString('N2', [cultureinfo]::InvariantCulture))" })
    }

    # One licensed person with 120 emails and nothing else, or a shared mailbox. -Log: the Power BI activity log of the run.
    function script:New-UlSeat {
        param([string[]]$Skus, [switch]$Desktop, [switch]$Shared, [switch]$Hold, [switch]$Capacity, [string]$Log, [int]$Age = -1, [string]$AgeOf, [hashtable]$Set = @{}, [string[]]$DropToken = @(), [hashtable]$Off = @{})
        $ctx = [UserContext]::new()
        $ctx.UPN = $script:ulUpn; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true; $ctx.SignInDataLoaded = $true
        $ctx.LastSignIn = '2026-10-25'; $ctx.DaysSinceSignIn = 9; $ctx.HasAnyActivity = $true
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 1500
        $ctx.HasExchangeEntitlement = $true; $ctx.HasTeamsEntitlement = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
        $ctx.EmailTotal = 120
        $ctx.UsesDesktop = [bool]$Desktop
        if ($Shared) { $ctx.MailboxType = 'SharedMailbox'; $ctx.IsSharedMailbox = $true }
        if ($Hold) { $ctx.IsLitigationHold = $true }
        foreach ($key in $Set.Keys) { $ctx.$key = $Set[$key] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($held in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $held) }
        $ctx.MonthlyCost = $monthly; $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = $Skus -join '+'
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:ulSku.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $ctx.UPN }
        if ($Age -ge 0) {
            $stamp = $script:ulRun.AddDays(-$Age).ToString('o', [cultureinfo]::InvariantCulture)
            $ctx.LicenseStateAsOfUtc = $script:ulRun
            $ctx.LicenseStateBySku = Get-LoaLicenseStateEvidence -AssignmentStates @(@{ skuId = '00000000-0000-0000-0000-000000000001'; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $stamp }) `
                -SkuIdToPartNumber @{ '00000000-0000-0000-0000-000000000001' = $AgeOf } -AsOfUtc $script:ulRun
        }
        $tokens = [System.Collections.Generic.List[string]]::new([string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'TeamsDeviceData', 'PstnData'))
        $tenant = @{
            SkuData = $script:ulSku; TenantFamily = 'Enterprise'; ReportPeriod = 'D90'; InactiveSignInDays = 30; ExoConnected = $true; MdoCoverageChecked = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{}; HasPbiPremiumCapacity = [bool]$Capacity
            PstnCallProfile = @{ $script:ulUpn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            PstnDataComplete = $true; PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true; PstnWindowDays = 90
        }
        foreach ($sku in $Off.Keys) {
            $tenant.UserLicenseOffTokensMap[$script:ulUpn] = @{ $sku = [System.Collections.Generic.HashSet[string]]::new([string[]]$Off[$sku], [StringComparer]::OrdinalIgnoreCase) }
            $tenant.UserDisabledPlansMap[$script:ulUpn] = [System.Collections.Generic.HashSet[string]]::new([string[]]$Off[$sku], [StringComparer]::OrdinalIgnoreCase)
        }
        if ($Log) {
            $tokens.Add('PbiActivityData')
            $tenant.PbiActivityComplete = $true; $tenant.PbiActivityWindowDays = 27; $tenant.PbiActivityDaysRead = 27; $tenant.PbiWorkspaceMapComplete = $true
            $tenant.PbiActivityProfile = @{}; $tenant.PbiDatasetMap = @{}
            $sku = switch ($Log) { 'viewF64' { 'F64' } 'viewPpu' { 'PPU' } default { 'Shared' } }
            $tenant.PbiWorkspaceMap = @{ 'ws-1' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = $sku; CapacityState = 'Active'; AllowsFreeViewers = ($sku -eq 'F64'); IsPpu = ($sku -eq 'PPU')
                    IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
            $tenant.PbiActivityLoaded = $true; $tenant.HasQualifyingPbiCapacity = ($sku -eq 'F64')
            if ($Log -ne 'zero') {
                $tenant.PbiActivityProfile = ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = $script:ulUpn; Activity = 'ViewReport'; IsSuccess = $true; WorkspaceId = 'ws-1'; DatasetId = ''; CreationTime = '2026-11-01T10:00:00Z' })
            }
        }
        $tenant.AvailableData = [string[]]@($tokens | Where-Object { $_ -notin $DropToken })
        return @{ Ctx = $ctx; Tenant = $tenant }
    }

    # The whole scenario set in its real order. A scenario that threw would read as "no card", so it stops the test.
    function script:Get-UlCards {
        param($Seat)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:ulScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on this account, which would read as no card: $($global:Error[0]) $($global:Error[0].ScriptStackTrace -split "`n" | Select-Object -First 1)" }
        return $recs
    }
    function script:Get-UlStamp($Card) {
        if ($null -eq $Card.Metadata -or -not $Card.Metadata.ContainsKey('FlaggedSkus')) { return @() }
        return @($Card.Metadata['FlaggedSkus'])
    }
    function script:Get-UlBooked($Cards) {
        $sum = [decimal]0
        foreach ($card in $Cards) { if ($card.Tier -le 2) { $sum += $card.Savings } }
        return $sum
    }
    # A card as one line, with the departmental license written as its twin.
    function script:Format-UlCard {
        param($Card, [string]$Dept, [string]$Twin)
        $text = "$($Card.Text)".Replace((Resolve-SkuFriendlyName $Dept), (Resolve-SkuFriendlyName $Twin))
        $stamp = @(Get-UlStamp $Card | ForEach-Object { if ($_ -eq $Dept) { $Twin } else { $_ } } | Sort-Object) -join ','
        return "$($Card.Tag)|$($Card.Tier)|$($Card.Confidence)|$($Card.Priority)|$($Card.Savings.ToString('0.00', [cultureinfo]::InvariantCulture))|$stamp|$text"
    }
}

Describe 'Unread licenses -- the catalogue and the lists' {
    It '<Dept> is read as <Twin>, in the module and in the coverage aliases' -ForEach $ulTwins {
        Get-LoaCommercialSku -Sku $Dept | Should -BeExactly $Twin
        Get-LoaCommercialSku -Sku $Dept.ToLowerInvariant() | Should -BeExactly $Twin
        $script:ulSku.SkuCoverageAliases[$Dept] | Should -BeExactly $Twin
        $script:ulSku.ExpensiveStandalone[$Dept] | Should -BeExactly (Resolve-SkuFriendlyName $Dept)
        Get-SkuMonthlyPrice $Dept | Should -BeGreaterThan 0
    }

    It 'every other part number is returned as it was given, another departmental one and an empty one included' {
        foreach ($sku in @('SPE_E3', 'POWER_BI_PRO', 'Teams_Premium_(for_Departments)', 'FLOW_PER_USER_DEPT', 'Contoso_DEPT')) { Get-LoaCommercialSku -Sku $sku | Should -BeExactly $sku }
        Get-LoaCommercialSku -Sku '' | Should -BeNullOrEmpty
        Get-LoaCommercialSku -Sku $null | Should -BeNullOrEmpty
    }

    It 'the two departmental Power BI licenses grant Power BI Pro, and Premium Per User is no Pro base' {
        Test-SkuGrantsPowerBiPro -Sku 'POWER_BI_PRO_DEPT' -SkuData $script:ulSku | Should -BeExactly 'Yes'
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_DEPT' -SkuData $script:ulSku | Should -BeExactly 'Yes'
        $base = Get-LoaPbiProBaseState -SkuList @('SPE_E5', 'POWER_BI_PRO_DEPT') -SkuData $script:ulSku
        $base.State | Should -BeExactly 'LivePro'
        $base.BaseSkus | Should -Be @('POWER_BI_PRO_DEPT', 'SPE_E5') -Because 'the standalone license comes first, as the commercial one does'
        (Get-LoaPbiProBaseState -SkuList @('SPE_E3', 'PBI_PREMIUM_PER_USER_DEPT') -SkuData $script:ulSku).State | Should -BeExactly 'Ppu'
    }

    It 'Teams Essentials with a Microsoft Entra identity supplies Teams; the other edition is not said to' {
        Test-SkuListHasTeamsBase -SkuList @('TEAMS_ESSENTIALS_AAD') -SkuData $script:ulSku | Should -BeTrue
        Test-SkuListHasTeamsBase -SkuList @('Teams_Ess') -SkuData $script:ulSku | Should -BeFalse
    }
}

Describe 'Unread licenses -- 095 reads an idle departmental license, and Planner Plan 1' {
    It '<Sku>: books <Booked> with its own price and stamp' -ForEach $ulIdle {
        $seat = New-UlSeat -Skus @('EXCHANGESTANDARD', $Sku)
        $mine = @(Get-UlCards $seat | Where-Object { (Get-UlStamp $_) -contains $Sku })
        $mine.Count | Should -Be 1
        $mine[0].Tag | Should -BeExactly 'INACTIVE_ADDON'
        $mine[0].Tier | Should -Be 2
        $mine[0].Confidence | Should -BeExactly 'Review'
        $mine[0].Savings | Should -BeOfType ([decimal])
        $mine[0].Savings | Should -Be $Booked
        Get-UlStamp $mine[0] | Should -Be @($Sku)
        $want = Expand-UlText $Text
        if ($want.EndsWith('*')) { $mine[0].Text.StartsWith($want.TrimEnd('*')) | Should -BeTrue -Because "the card reads: $($mine[0].Text)" }
        else { $mine[0].Text | Should -BeExactly $want }
    }

    It '<Sku>: a license assigned five days ago books nothing yet and keeps its stamp' -ForEach $ulIdle {
        $seat = New-UlSeat -Skus @('EXCHANGESTANDARD', $Sku) -Age 5 -AgeOf $Sku
        $mine = @(Get-UlCards $seat | Where-Object { (Get-UlStamp $_) -contains $Sku })
        $mine.Count | Should -Be 1
        $mine[0].Savings | Should -Be 0
        $mine[0].Metadata['GraceWindowDays'] | Should -Be $Window
        $mine[0].Text | Should -Match ([regex]::Escape((Expand-UlText ('{e:' + $Cost.ToString([cultureinfo]::InvariantCulture) + '}'))))
        if ($Sku -in 'PROJECT_PLAN1_DEPT', 'PROJECT_P1') { $mine[0].Text | Should -Match 'Planner and Project web app usage is not captured' }
    }

    It 'in use, nothing is put forward (<Name>)' -ForEach @(
        @{ Name = 'Project Plan 1, Office desktop use'; Sku = 'PROJECT_PLAN1_DEPT'; Product = '' }
        @{ Name = 'Planner Plan 1, Office desktop use'; Sku = 'PROJECT_P1'; Product = '' }
        @{ Name = 'Visio Plan 2, a Visio activation'; Sku = 'VISIO_PLAN2_DEPT'; Product = 'Visio' }
        @{ Name = 'Project Plan 3, a Project activation'; Sku = 'PROJECT_PLAN3_DEPT'; Product = 'Project' }
    ) {
        $idle = New-UlSeat -Skus @('EXCHANGESTANDARD', $Sku)
        @(Get-UlCards $idle | Where-Object { (Get-UlStamp $_) -contains $Sku }).Count | Should -Be 1 -Because 'the idle account has the card'
        $seat = New-UlSeat -Skus @('EXCHANGESTANDARD', $Sku) -Desktop
        if ($Product) { $seat.Tenant.Lookups.Activations[$script:ulUpn] = @([pscustomobject]@{ 'Product Type' = $Product }) }
        @(Get-UlCards $seat | Where-Object { (Get-UlStamp $_) -contains $Sku }).Count | Should -Be 0
    }

    It 'a Plan 1 already held is named, whichever edition it is, and the whole Plan 2 or 3 is booked (<Sku> beside <Held>)' -ForEach @(
        @{ Sku = 'VISIOCLIENT'; Held = 'VISIO_PLAN1_DEPT'; Full = 156.00d }
        @{ Sku = 'VISIO_PLAN2_DEPT'; Held = 'VISIO_PLAN1_DEPT'; Full = 156.00d }
        @{ Sku = 'PROJECTPROFESSIONAL'; Held = 'PROJECT_PLAN1_DEPT'; Full = 351.60d }
        @{ Sku = 'PROJECT_PLAN3_DEPT'; Held = 'PROJECT_P1'; Full = 312.00d }
    ) {
        $seat = New-UlSeat -Skus @('EXCHANGESTANDARD', $Sku, $Held) -Desktop
        $mine = @(Get-UlCards $seat | Where-Object { (Get-UlStamp $_) -contains $Sku })
        $mine.Count | Should -Be 1
        $mine[0].Savings | Should -Be $Full
        $mine[0].Text | Should -Match ([regex]::Escape("The user already holds $(Resolve-SkuFriendlyName $Held), so removing this plan"))
    }
}

Describe 'Unread licenses -- every card of a departmental license is its twin''s card' {
    It '<Name>' -ForEach $ulChain {
        $seatArgs = $Seat.Clone()
        $deptCards = Get-UlCards (New-UlSeat -Skus @($With + $Dept) @seatArgs -AgeOf $Dept)
        $twinCards = Get-UlCards (New-UlSeat -Skus @($With + $Twin) @seatArgs -AgeOf $Twin)
        @($twinCards | Where-Object { $_.Tag -eq $Expect }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the commercial license raises the card this row is about'
        # 085 reads the commercial Power BI Pro as one of its E5 add-ons and the departmental one not: with one add-on it books nothing, and that note is left out here.
        $want = @($twinCards | Where-Object { $_.Tag -ne 'E5_CONSOLIDATION' } | ForEach-Object { Format-UlCard -Card $_ -Dept $Dept -Twin $Twin })
        $have = @($deptCards | Where-Object { $_.Tag -ne 'E5_CONSOLIDATION' } | ForEach-Object { Format-UlCard -Card $_ -Dept $Dept -Twin $Twin })
        $have -join "`n" | Should -BeExactly ($want -join "`n")
        @(@($twinCards) + @($deptCards) | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' -and $_.Savings -gt 0 }).Count | Should -Be 0
        @($deptCards | Where-Object { (Get-UlStamp $_) -contains $Twin }).Count | Should -Be 0 -Because 'no card names a license the account does not hold'
    }

    It 'the card names the license the account holds: Power BI Pro Dept (<Tag>)' -ForEach @(
        @{ Tag = 'PBI_SHELFWARE'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero' } }
        @{ Tag = 'DUPLICATE'; With = @('SPE_E5'); Seat = @{ Desktop = $true } }
        @{ Tag = 'NON_HUMAN_ADDON'; With = @('EXCHANGESTANDARD'); Seat = @{ Shared = $true; Hold = $true } }
    ) {
        $seatArgs = $Seat.Clone()
        $card = @(Get-UlCards (New-UlSeat -Skus @($With + 'POWER_BI_PRO_DEPT') @seatArgs) | Where-Object { $_.Tag -eq $Tag })
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match 'Power BI Pro Dept'
        $card[0].Savings | Should -Be 145.20d
    }

    # Four of the six have the list price of their twin, so a price, a name or a group read from the twin would not show above. Here the held license alone costs 2.00
    # a month more and comes from its own group; its twin is then given the same.
    It '<Name>: price and group note are those of the license the account holds' -ForEach $ulChain {
        $prices = $script:ulSku.MonthlyPrices
        $seatArgs = $Seat.Clone()
        $lines = foreach ($sku in $Dept, $Twin) {
            $before = $prices[$sku]
            try {
                # Same starting price for both, where the two differ (the Project licenses are not in this list).
                $prices[$sku] = [decimal]$prices[$Twin] + 2
                $seatArgs['Set'] = @{ LicenseGroupsBySku = @{ $sku = @('Contoso Held License') } }
                $cards = Get-UlCards (New-UlSeat -Skus @($With + $sku) @seatArgs -AgeOf $sku)
                @($cards | Where-Object { $_.Tag -ne 'E5_CONSOLIDATION' } | ForEach-Object { Format-UlCard -Card $_ -Dept $Dept -Twin $Twin }) -join "`n"
            } finally { $prices[$sku] = $before }
        }
        $lines[0] | Should -Match ([regex]::Escape($Expect))
        $lines[0] | Should -BeExactly $lines[1]
    }

    It '<Tag>: the figure, the name and the group of the held <Dept>, each unlike its twin' -ForEach @(
        @{ Tag = 'PBI_OVERLAP'; Dept = 'POWER_BI_PRO_DEPT'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Seat = @{ Desktop = $true }; Saving = 169.20d; Name = 'Power BI Pro Dept'; Group = $false }
        @{ Tag = 'PBI_SHELFWARE'; Dept = 'POWER_BI_PRO_DEPT'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero' }; Saving = 169.20d; Name = 'Power BI Pro Dept'; Group = $true }
        @{ Tag = 'PBI_PPU_SHELFWARE'; Dept = 'PBI_PREMIUM_PER_USER_DEPT'; With = @('SPE_E3'); Seat = @{ Desktop = $true; Log = 'zero' }; Saving = 273.60d; Name = 'its Power BI Premium Per User Dept license'; Group = $true }
        @{ Tag = 'PBI_PPU_SHELFWARE'; Dept = 'POWER_BI_PRO_DEPT'; With = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Seat = @{ Desktop = $true; Log = 'zero' }; Saving = 418.80d; Name = ''; Group = $false }
        @{ Tag = 'VISIO_SEEDED'; Dept = 'VISIO_PLAN1_DEPT'; With = @('SPE_E3'); Seat = @{ Desktop = $true }; Saving = 75.60d; Name = 'Visio Plan 1'; Group = $false }
    ) {
        $prices = $script:ulSku.MonthlyPrices
        $before = $prices[$Dept]
        try {
            $prices[$Dept] = [decimal]$before + 2
            $seatArgs = $Seat.Clone()
            $seatArgs['Set'] = @{ LicenseGroupsBySku = @{ $Dept = @('Contoso Held License') } }
            $card = @(Get-UlCards (New-UlSeat -Skus @($With + $Dept) @seatArgs) | Where-Object { $_.Tag -eq $Tag })
        } finally { $prices[$Dept] = $before }
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $Saving
        $card[0].Text.Contains($Name) | Should -BeTrue -Because "the card reads: $($card[0].Text)"
        $card[0].Text.Contains('Contoso Held License') | Should -Be $Group -Because "the card reads: $($card[0].Text)"
    }

    It 'the report sentence about unused Power BI Pro asks about the group of the held license (<Sku>)' -ForEach @(
        @{ Sku = 'POWER_BI_PRO_DEPT' }, @{ Sku = 'POWER_BI_PRO' }
    ) {
        $say = {
            param($Map)
            $seat = New-UlSeat -Skus @('SPE_E3', $Sku) -Desktop -Log 'zero' -Set @{ LicenseGroupsBySku = $Map }
            $card = @(Get-UlCards $seat | Where-Object { $_.Tag -eq 'PBI_SHELFWARE' })
            & (Get-Module AssessmentText) { param($c, $r, $w) Get-LoaFindingText -Context $c -Recommendation $r -Ordinal 1 -Row $w -ReportPeriod 'D90' -Evidence @{} } $seat.Ctx $card[0] ([pscustomobject]@{ Assessment = $card[0].Text })
        }
        & $say @{ $Sku = @('Contoso Held License') } | Should -Match 'Check the group assignment and any other access it provides\.'
        & $say @{} | Should -Not -Match 'Check the group assignment'
    }

    It '240 reads the price of the held license' {
        $def = @($script:ulScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' })
        $prices = $script:ulSku.MonthlyPrices
        $before = $prices['POWER_BI_PRO_DEPT']
        try {
            $prices['POWER_BI_PRO_DEPT'] = [decimal]$before + 2
            $seat = New-UlSeat -Skus @('SPE_E5', 'POWER_BI_PRO_DEPT') -Desktop
            $none = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $card = @(& $def[0].Evaluate $seat.Ctx $none $seat.Tenant | Where-Object { $null -ne $_ })
        } finally { $prices['POWER_BI_PRO_DEPT'] = $before }
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 169.20d
    }

    It '240 books the standalone license beside an E5 suite where no earlier card did, and stands down where one did' {
        $def = @($script:ulScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' })
        $def.Count | Should -Be 1
        $seat = New-UlSeat -Skus @('SPE_E5', 'POWER_BI_PRO_DEPT') -Desktop
        $none = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $card = @(& $def[0].Evaluate $seat.Ctx $none $seat.Tenant | Where-Object { $null -ne $_ })
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 145.20d
        $card[0].Text | Should -Match 'Standalone Power BI Pro Dept'
        $prior = [Recommendation]::new(); $prior.Tag = 'DUPLICATE'; $prior.Tier = 2; $prior.Savings = 145.20d; $prior.Metadata = @{ FlaggedSkus = [string[]]@('POWER_BI_PRO_DEPT') }
        $none['DUPLICATE'] = [System.Collections.Generic.List[Recommendation]]::new(); $none['DUPLICATE'].Add($prior)
        @(& $def[0].Evaluate $seat.Ctx $none $seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be 0
    }

    It '(control) 177 does not accuse a holder of a departmental license whose Power BI plan is switched off (<Dept>)' -ForEach @(
        @{ Dept = 'POWER_BI_PRO_DEPT' }, @{ Dept = 'PBI_PREMIUM_PER_USER_DEPT' }
    ) {
        $off = @{ SPE_E5 = @('BI_AZURE_P2', 'POWER_BI_PRO') }
        $control = Get-UlCards (New-UlSeat -Skus @('SPE_E5') -Desktop -Log 'viewShared' -Off $off)
        @($control | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 1 -Because 'non-vacuity: the suite alone, with its plan off, is asked about'
        $cards = Get-UlCards (New-UlSeat -Skus @('SPE_E5', $Dept) -Desktop -Log 'viewShared' -Off $off)
        @($cards | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0
    }

    It '(control) 177 does not accuse the holder of a departmental license whose own Power BI plan is switched off (<Dept>)' -ForEach @(
        @{ Dept = 'POWER_BI_PRO_DEPT' }, @{ Dept = 'PBI_PREMIUM_PER_USER_DEPT' }
    ) {
        $control = Get-UlCards (New-UlSeat -Skus @('SPE_E3') -Desktop -Log 'viewShared')
        @($control | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 1 -Because 'non-vacuity: the suite alone has no Power BI Pro'
        $cards = Get-UlCards (New-UlSeat -Skus @('SPE_E3', $Dept) -Desktop -Log 'viewShared' -Off @{ $Dept = @('BI_AZURE_P2', 'POWER_BI_PRO') })
        @($cards | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0
    }

    It '026 puts an unneeded departmental Project Plan 3 on a shared mailbox forward at its own price' {
        $mine = @(Get-UlCards (New-UlSeat -Skus @('EXCHANGESTANDARD', 'PROJECT_PLAN3_DEPT') -Shared -Hold) | Where-Object { (Get-UlStamp $_) -contains 'PROJECT_PLAN3_DEPT' })
        $mine.Count | Should -Be 1
        $mine[0].Tag | Should -BeExactly 'NON_HUMAN_ADDON'
        $mine[0].Savings | Should -Be 312.00d
    }

    It '178 advises on the departmental Pro alone while a Premium Per User license is too recent to judge' {
        $lines = foreach ($pro in 'POWER_BI_PRO_DEPT', 'POWER_BI_PRO') {
            $card = @(Get-UlCards (New-UlSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', $pro) -Desktop -Log 'zero' -Age 5 -AgeOf 'PBI_PREMIUM_PER_USER') | Where-Object { $_.Tag -eq 'PBI_PPU_SHELFWARE' })
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be 145.20d
            Get-UlStamp $card[0] | Should -Contain $pro
            $card[0].Text | Should -Match ([regex]::Escape('Consider whether its Power BI Pro license is still needed.'))
            Format-UlCard -Card $card[0] -Dept 'POWER_BI_PRO_DEPT' -Twin 'POWER_BI_PRO'
        }
        $lines[0] | Should -BeExactly $lines[1]
    }

    It '178 leaves out a departmental Pro another card has already claimed (<Tag>)' -ForEach @(@{ Tag = 'PBI_OVERLAP' }, @{ Tag = 'DUPLICATE' }) {
        $def = @($script:ulScenarios | Where-Object { $_.Tag -eq 'PBI_PPU_SHELFWARE' })
        $def.Count | Should -Be 1
        $seat = New-UlSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO_DEPT') -Desktop -Log 'zero'
        $priors = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $card = @(& $def[0].Evaluate $seat.Ctx $priors $seat.Tenant | Where-Object { $null -ne $_ })
        $card[0].Savings | Should -Be 394.80d -Because 'without a claim both licenses are in the figure'
        $prior = [Recommendation]::new(); $prior.Tag = $Tag; $prior.Tier = 2; $prior.Savings = 145.20d; $prior.Metadata = @{ FlaggedSkus = [string[]]@('POWER_BI_PRO_DEPT') }
        $priors[$Tag] = [System.Collections.Generic.List[Recommendation]]::new(); $priors[$Tag].Add($prior)
        $card = @(& $def[0].Evaluate $seat.Ctx $priors $seat.Tenant | Where-Object { $null -ne $_ })
        $card[0].Savings | Should -Be 249.60d
        Get-UlStamp $card[0] | Should -Be @('PBI_PREMIUM_PER_USER')
    }

    It '(control) both editions of one product are never counted twice (<Name>)' -ForEach @(
        @{ Name = 'Power BI Pro, no log'; Skus = @('POWER_BI_PRO', 'POWER_BI_PRO_DEPT'); Log = ''; Max = 290.40d }
        @{ Name = 'Power BI Pro, no event'; Skus = @('POWER_BI_PRO', 'POWER_BI_PRO_DEPT'); Log = 'zero'; Max = 290.40d }
        @{ Name = 'Premium Per User, no event'; Skus = @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_DEPT'); Log = 'zero'; Max = 499.20d }
        @{ Name = 'Premium Per User and Pro, no event'; Skus = @('PBI_PREMIUM_PER_USER_DEPT', 'POWER_BI_PRO_DEPT', 'POWER_BI_PRO'); Log = 'zero'; Max = 540.00d }
        @{ Name = 'Visio Plan 2'; Skus = @('VISIOCLIENT', 'VISIO_PLAN2_DEPT'); Log = ''; Max = 312.00d }
        @{ Name = 'Plan 1 of Planner and Project'; Skus = @('PROJECT_P1', 'PROJECT_PLAN1_DEPT'); Log = ''; Max = 214.08d }
        @{ Name = 'Project Plan 3 and the Planner Plan 1 it would step down to'; Skus = @('PROJECTPROFESSIONAL', 'PROJECT_P1'); Log = ''; Max = 461.28d }
    ) {
        $seat = New-UlSeat -Skus @(@('EXCHANGESTANDARD') + $Skus) -Log $Log
        $cards = @(Get-UlCards $seat | Where-Object { $_.Savings -gt 0 -and $_.Tier -le 2 })
        $named = @($cards | ForEach-Object { Get-UlStamp $_ } | Where-Object { $_ -in $Skus })
        $named.Count | Should -BeGreaterThan 0
        @($named | Group-Object | Where-Object Count -gt 1).Count | Should -Be 0 -Because "each license is claimed by one card: $($named -join ', ')"
        Get-UlBooked $cards | Should -BeLessOrEqual $Max
    }
}

Describe 'Unread licenses -- check 31 (091) reads Teams Essentials' {
    BeforeAll {
        $script:ulQuiet = @{ EmailTotal = 0 }
        function script:Get-UlTeamsCard($Seat) { return @(Get-UlCards $Seat | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }) }
        # 091 itself: on an account with no activity at all, 050 and the sign-in cards answer first in the chain.
        function script:Invoke-Ul091($Seat) {
            $def = @($script:ulScenarios | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' })
            $none = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            return @(& $def[0].Evaluate $Seat.Ctx $none $Seat.Tenant | Where-Object { $null -ne $_ })
        }
    }

    It 'Teams Essentials (Microsoft Entra identity) takes the wording of the other standalone Teams licenses' {
        $card = Invoke-Ul091 (New-UlSeat -Skus @('TEAMS_ESSENTIALS_AAD') -Set $script:ulQuiet)
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        $card[0].Savings | Should -Be 42.00d
        Get-UlStamp $card[0] | Should -Be @('TEAMS_ESSENTIALS_AAD')
        $card[0].Text | Should -BeExactly (Expand-UlText 'Holds Microsoft Teams Essentials (AAD Identity) ({e:3.50}/mo) with 0 Teams activity, and no use of the bundled Exchange Online Kiosk mailbox, Office for the Web, SharePoint, or OneDrive either. Reclaiming this license may be worth considering. Annual savings: {e:42.00}.')
    }

    It 'Teams Essentials (the other edition) has its own wording, without a mailbox' {
        $card = Invoke-Ul091 (New-UlSeat -Skus @('Teams_Ess') -Set $script:ulQuiet)
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 1
        $card[0].Savings | Should -Be 42.00d
        Get-UlStamp $card[0] | Should -Be @('Teams_Ess')
        $card[0].Text | Should -BeExactly (Expand-UlText 'Holds Microsoft Teams Essentials ({e:3.50}/mo) with 0 Teams activity, and no use of Office for the Web, SharePoint, or OneDrive either. Reclaiming this license may be worth considering. Annual savings: {e:42.00}.')
    }

    It 'mail belongs to another license where Teams Essentials has no mailbox, and blocks where it has one' {
        $own = Invoke-Ul091 (New-UlSeat -Skus @('EXCHANGESTANDARD', 'Teams_Ess'))
        $own.Count | Should -Be 1
        $own[0].Savings | Should -Be 42.00d
        $own[0].Tier | Should -Be 2 -Because 'the account holds another paid license'
        $own[0].Text | Should -Not -Match 'mailbox'
        $kiosk = Invoke-Ul091 (New-UlSeat -Skus @('EXCHANGESTANDARD', 'TEAMS_ESSENTIALS_AAD'))
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be 0
        $kiosk[0].Text | Should -Match 'mailbox'
    }

    It 'meetings in the calendar belong to another license too (<Sku>)' -ForEach @(
        @{ Sku = 'Teams_Ess'; Cards = 1 }, @{ Sku = 'TEAMS_ESSENTIALS_AAD'; Cards = 0 }
    ) {
        $seat = New-UlSeat -Skus @($Sku) -Set $script:ulQuiet
        $seat.Ctx.Email = [pscustomobject]@{ 'Meeting Created Count' = '0'; 'Meeting Interacted Count' = '4' }
        (Get-LoaCalendarUseReading -Ctx $seat.Ctx).State | Should -BeExactly 'Used' -Because 'non-vacuity: the calendar shows use'
        (Invoke-Ul091 $seat).Count | Should -Be $Cards
    }

    It '<Sku>, <Name>: nothing is booked and the card names only what the license has' -ForEach @(
        @{ Sku = 'Teams_Ess'; Name = 'OneDrive in use'; Set = @{ EmailTotal = 0; ODTotal = 5 }; Drop = @(); Text = 'but Office for the Web, SharePoint, or OneDrive shows activity. Removing it may also remove web/file access that no other license on the account provides -- review whether Teams is genuinely needed before reclaiming.' }
        @{ Sku = 'Teams_Ess'; Name = 'the apps report not read'; Set = @{ EmailTotal = 0 }; Drop = @('M365AppUsageData'); Text = 'so the bundled workloads cannot be confirmed idle. Removing it may also remove web/file access that no other license on the account provides -- confirm that no Office for the Web, SharePoint or OneDrive use depends on it before reclaiming.' }
        @{ Sku = 'TEAMS_ESSENTIALS_AAD'; Name = 'OneDrive in use'; Set = @{ EmailTotal = 0; ODTotal = 5 }; Drop = @(); Text = 'but the bundled Exchange Online Kiosk mailbox, Office for the Web, SharePoint, or OneDrive shows activity. Full removal would also remove mailbox/web/file access -- review whether Teams is genuinely needed before reclaiming.' }
    ) {
        $card = Invoke-Ul091 (New-UlSeat -Skus @($Sku) -Set $Set -DropToken $Drop)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Tier | Should -Be 2
        $card[0].Text.Contains($Text) | Should -BeTrue -Because "the card reads: $($card[0].Text)"
    }

    It 'beside a suite with SharePoint, web and file use is not laid at the door of Teams Essentials (<Name>)' -ForEach @(
        @{ Name = 'OneDrive in use'; With = @('SPE_E3'); Set = @{ EmailTotal = 0; ODTotal = 5 }; Drop = @(); Saving = 0
           Text = 'shows activity. SharePoint access also comes with Microsoft 365 E3, so such use may not depend on the Teams license -- review whether Teams is genuinely needed before reclaiming.' }
        @{ Name = 'the apps report not read'; With = @('SPE_E3'); Set = @{ EmailTotal = 0 }; Drop = @('M365AppUsageData'); Saving = 0
           Text = 'cannot be confirmed idle. SharePoint access also comes with Microsoft 365 E3, so such use may not depend on the Teams license -- confirm that no Office for the Web, SharePoint or OneDrive use depends on it before reclaiming.' }
        @{ Name = 'two licenses with SharePoint'; With = @('SPE_E3', 'SHAREPOINTSTANDARD'); Set = @{ EmailTotal = 0; ODTotal = 5 }; Drop = @(); Saving = 0
           Text = 'SharePoint access also comes with Microsoft 365 E3 and SharePoint' }
        @{ Name = 'SharePoint in use'; With = @('SPE_E3'); Set = @{ EmailTotal = 0; SPTotal = 5 }; Drop = @(); Saving = 42
           Text = 'it is attributable to the co-held Microsoft 365 E3 license, which independently provides SharePoint access. This assessment covers only' }
    ) {
        $card = Invoke-Ul091 (New-UlSeat -Skus @($With + 'Teams_Ess') -Set $Set -DropToken $Drop)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be $Saving
        $card[0].Text.Contains($Text) | Should -BeTrue -Because "the card reads: $($card[0].Text)"
        $card[0].Text | Should -Not -Match 'remove web/file access|own bundled SharePoint'
    }

    It 'both editions beside a suite with Teams are each claimed once, whatever their order (<Skus>)' -ForEach @(
        @{ Skus = @('SPE_E3', 'TEAMS_ESSENTIALS_AAD', 'Teams_Ess') }, @{ Skus = @('SPE_E3', 'Teams_Ess', 'TEAMS_ESSENTIALS_AAD') }
    ) {
        $cards = Get-UlCards (New-UlSeat -Skus $Skus)
        foreach ($sku in 'TEAMS_ESSENTIALS_AAD', 'Teams_Ess') {
            $mine = @($cards | Where-Object { (Get-UlStamp $_) -contains $sku })
            $mine.Count | Should -Be 1 -Because $sku
            $mine[0].Savings | Should -Be 42.00d
        }
    }

    It 'Teams in use, nothing is put forward (<_>)' -ForEach @('Teams_Ess', 'TEAMS_ESSENTIALS_AAD') {
        (Invoke-Ul091 (New-UlSeat -Skus @($_) -Set $script:ulQuiet)).Count | Should -Be 1 -Because 'the idle account has the card'
        (Invoke-Ul091 (New-UlSeat -Skus @($_) -Set @{ EmailTotal = 0; TeamsTotal = 5 })).Count | Should -Be 0
    }

    It 'a separate Teams Phone license holds both (<_>)' -ForEach @('Teams_Ess', 'TEAMS_ESSENTIALS_AAD') {
        $card = Invoke-Ul091 (New-UlSeat -Skus @($_, 'MCOEV') -Set $script:ulQuiet)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Match 'Reclaiming it is not proposed while the telephone service is open'
    }

    It 'every card beside <With> is the card of the other standalone Teams licenses (<Name>)' -ForEach @(
        @{ With = 'SPE_E3'; Name = 'apps in use, no Teams'; Seat = @{ Desktop = $true } }
        @{ With = 'SPE_E3'; Name = 'mail only'; Seat = @{} }
        @{ With = 'SPE_E5'; Name = 'mail only'; Seat = @{} }
        @{ With = 'ENTERPRISEPACK'; Name = 'mail only'; Seat = @{} }
        @{ With = 'Microsoft_365_E3_(no_Teams)'; Name = 'mail only'; Seat = @{} }
        @{ With = 'EXCHANGESTANDARD'; Name = 'mail only'; Seat = @{} }
        @{ With = 'SPE_E3'; Name = 'Teams in use'; Seat = @{ Desktop = $true; Set = @{ EmailTotal = 120; TeamsTotal = 40 } } }
    ) {
        $seatArgs = $Seat.Clone()
        $price = { param($sku) ([decimal](Get-SkuMonthlyPrice $sku) * 12) }
        $gap = (& $price 'Microsoft_Teams_EEA_New') - (& $price 'TEAMS_ESSENTIALS_AAD')
        $lines = foreach ($sku in 'TEAMS_ESSENTIALS_AAD', 'Microsoft_Teams_EEA_New') {
            $cards = Get-UlCards (New-UlSeat -Skus @($With, $sku) @seatArgs)
            # The figure apart from this license's own price: a card that stamps it books it once.
            @($cards | ForEach-Object {
                $claims = (Get-UlStamp $_) -contains $sku
                $rest = $_.Savings - $(if ($claims -and $_.Savings -gt 0) { & $price $sku } else { [decimal]0 })
                "$($_.Tag)|$($_.Tier)|$($_.Confidence)|$($rest.ToString('0.00', [cultureinfo]::InvariantCulture))|$claims"
            }) -join "`n"
        }
        $gap | Should -BeGreaterThan 0 -Because 'non-vacuity: the two licenses have different prices'
        $lines[0] | Should -Not -BeNullOrEmpty
        $lines[0] | Should -BeExactly $lines[1]
    }

    It 'beside a suite with Teams, the Microsoft Entra edition is a duplicate, claimed once' {
        $cards = @(Get-UlCards (New-UlSeat -Skus @('SPE_E3', 'TEAMS_ESSENTIALS_AAD') -Desktop) | Where-Object { (Get-UlStamp $_) -contains 'TEAMS_ESSENTIALS_AAD' })
        $cards.Count | Should -Be 1
        $cards[0].Tag | Should -BeExactly 'DUPLICATE'
        $cards[0].Savings | Should -Be 42.00d
    }
}
