# PaidPool.Tests.ps1 -- audit finding 04a: the unassigned-licence pool counts only the seats shown to be paid.
# Graph path: Add-SubscriptionToLifecycleMap -> Read-LoaSubscriptionLifecycle -> Get-LoaPaidPool -> executive summary.
# Export path: Export-SkuInventoryCsv -> Import-Csv -> Get-LoaPaidPool -> remediation plan.
# Synthetic licences and counts only. SPE_E3 is 39.67 a month in the shipped catalogue, 476.04 a year.

BeforeDiscovery { $script:ppHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue) }

BeforeAll {
    $script:ppRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:ppRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    $null = Initialize-SkuData -ScriptRoot $script:ppRoot
    foreach ($name in 'SkuInventory', 'OutputWriter', 'SummaryEngine', 'RemediationEngine') {
        Import-Module "$script:ppRoot\modules\$name.psm1" -Force -DisableNameChecking
    }

    function script:New-PpSub {
        param([int]$Seats, $Trial = $false, [string]$Status = 'Enabled', [string]$Next = '', [string]$Sku = 'SPE_E3')
        $sub = @{ skuPartNumber = $Sku; status = $Status; totalLicenses = $Seats; nextLifecycleDateTime = $Next; id = [guid]::NewGuid().ToString() }
        if ($null -ne $Trial) { $sub.isTrial = $Trial }
        $sub
    }
    # The lifecycle map as the collector builds it: every subscription added, then the list marked complete.
    function script:New-PpMap {
        param([hashtable[]]$Subscriptions, [switch]$Incomplete)
        $module = Get-Module SkuInventory
        $map = @{}
        foreach ($sub in $Subscriptions) { & $module { param($m, $s) Add-SubscriptionToLifecycleMap -Map $m -Subscription $s } $map $sub }
        if (-not $Incomplete) { foreach ($entry in $map.Values) { $entry.ListComplete = $true } }
        $map
    }
    function script:New-PpSku {
        param([string]$Sku = 'SPE_E3', [int]$Total, [int]$Consumed, [int]$Warning = 0)
        [PSCustomObject]@{
            SkuPartNumber = $Sku; SkuId = [guid]::NewGuid().ToString(); AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            ConsumedUnits = $Consumed; PrepaidUnits = [PSCustomObject]@{ Enabled = ($Total - $Warning); Warning = $Warning; Suspended = 0 }
        }
    }
    # The Word report's .txt parse loop, cut from the shipped script and run under StrictMode as the script runs it.
    function script:Read-PpTxt {
        param([string]$Path)
        $source = Get-Content -LiteralPath (Join-Path $script:ppRoot 'postprocess\M365-AssessmentDoc.ps1') -Raw -Encoding UTF8
        $from = $source.IndexOf('$loaGroup =')
        $groups = $source.Substring($from, $source.IndexOf("`n", $source.IndexOf('$loaAmount =', $from)) - $from)
        $start = $source.IndexOf('function Get-LineValue([string]$line) {')
        $end = $source.IndexOf('Override financial data from HTML heatmap')
        if ($from -lt 0 -or $start -lt 0 -or $end -le $start) { throw 'the .txt parse loop anchors moved' }
        $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8)
        $CustomerName = 'Contoso'
        & ([scriptblock]::Create("Set-StrictMode -Version Latest`n" + $groups + "`n" + $source.Substring($start, $end - $start) + "`n`$result"))
    }
    # The Word report's POOL_SKUS override, cut from the shipped script.
    function script:Read-PpPoolSkus {
        param([string]$Html)
        $source = Get-Content -LiteralPath (Join-Path $script:ppRoot 'postprocess\M365-AssessmentDoc.ps1') -Raw -Encoding UTF8
        $start = $source.IndexOf("if (`$htmlContent -match 'const POOL_SKUS")
        $end = $source.IndexOf("if (`$htmlContent -match 'const SUB_ALERTS")
        if ($start -lt 0 -or $end -le $start) { throw 'the POOL_SKUS block anchors moved' }
        $htmlContent = $Html
        $deDE = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
        $result = @{ poolWaste = @{ items = @(); total = '' } }
        & ([scriptblock]::Create("Set-StrictMode -Version Latest`n" + $source.Substring($start, $end - $start))) 6>$null
        $result
    }
    # One SPE_E3 licence with the given paid and trial seats; the trial renews first.
    function script:New-PpTenant {
        param([int]$Paid, [int]$Trial, [int]$Consumed)
        $subs = @()
        if ($Paid -gt 0) { $subs += New-PpSub -Seats $Paid -Next '2027-06-30T12:00:00Z' }
        if ($Trial -gt 0) { $subs += New-PpSub -Seats $Trial -Trial $true -Next '2027-01-15T12:00:00Z' }
        @{ Skus = @(New-PpSku -Total ($Paid + $Trial) -Consumed $Consumed); Inventory = @{ LkpSubscription = (New-PpMap -Subscriptions $subs) } }
    }
    function script:New-PpUserRow {
        param([string]$Upn = 'user@contoso.com', [string]$Category = 'No Findings', [decimal]$Cost = 0, [decimal]$Savings = 0, [string]$Tags = '', [string]$Tier = '')
        [PSCustomObject]@{
            'User Principal Name' = $Upn; 'Assessment Category' = $Category; 'Annual License Cost (EUR)' = $Cost
            'Estimated Annual Savings (EUR)' = $Savings; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = ''
            'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
            'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = $Tags; 'Assessment Tier' = $Tier
        }
    }
    function script:Get-PpSummary {
        param($Tenant, $Users = @(New-PpUserRow))
        Build-ExecutiveSummary -UserRows $Users -SkuInventoryData $Tenant.Inventory -SubscribedSkus $Tenant.Skus
    }
    function script:Get-PpOverview {
        param($Rows, [string]$Category)
        $row = @($Rows | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq $Category })
        if ($row.Count -ne 1) { throw "expected one Overview row '$Category', found $($row.Count)" }
        ConvertTo-StableDecimal $row[0].'Annual Amount (EUR)'
    }
    function script:Export-PpInventory {
        param($Tenant, [string]$Folder)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus $Tenant.Skus -SkuInventoryData $Tenant.Inventory -OutputFolder $Folder -Timestamp '20990101_000000'
        @(Import-Csv -LiteralPath $path)
    }
    function script:New-PpRow {
        param([hashtable]$Cells)
        $base = [ordered]@{ SkuPartNumber = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'; Total = '25'; ConsumedUnits = '17'; Available = '8'
            'Monthly Unit Price (EUR)' = '39.67'; 'Subscription Status' = 'Enabled'; 'Next Lifecycle Date' = '15/01/2027'; 'Is Trial' = 'False' }
        foreach ($key in $Cells.Keys) { if ($null -eq $Cells[$key]) { $base.Remove($key) } else { $base[$key] = $Cells[$key] } }
        [PSCustomObject]$base
    }
    function script:Get-PpPlan {
        param($SkuRows)
        $actions = Import-RemediationActions -Path (Join-Path $script:ppRoot 'remediation\RemediationActions.json')
        Build-RemediationPlan -UserRows @() -SkuRows $SkuRows -ActionData $actions -Config @{ HourlyRateEUR = [decimal]125 }
    }
    function script:Get-PpPoolPackage {
        param($Plan)
        @($Plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' })
    }
}

Describe 'The lifecycle map splits active seats into paid and trial' {
    It 'counts Enabled and Warning subscriptions only, paid and trial apart' {
        $map = New-PpMap -Subscriptions @(
            (New-PpSub -Seats 12), (New-PpSub -Seats 8 -Status 'Warning'), (New-PpSub -Seats 5 -Trial $true),
            (New-PpSub -Seats 100 -Status 'Suspended'), (New-PpSub -Seats 200 -Status 'LockedOut'), (New-PpSub -Seats 400 -Status 'Deleted'),
            (New-PpSub -Seats 800 -Trial $true -Status 'Expired'))
        $map['SPE_E3'].PaidLicenses | Should -Be 20
        $map['SPE_E3'].TrialLicenses | Should -Be 5
        $map['SPE_E3'].UnclassifiedSubscriptions | Should -Be 0
    }
    It 'counts an active subscription with no trial flag as neither paid nor trial: <Name>' -ForEach @(
        @{ Name = 'flag absent'; Sub = @{ skuPartNumber = 'SPE_E3'; status = 'Enabled'; totalLicenses = 4 } }
        @{ Name = 'flag null'; Sub = @{ skuPartNumber = 'SPE_E3'; status = 'Enabled'; totalLicenses = 4; isTrial = $null } }
        @{ Name = 'flag as the text False'; Sub = @{ skuPartNumber = 'SPE_E3'; status = 'Enabled'; totalLicenses = 4; isTrial = 'False' } }
        @{ Name = 'flag as a number'; Sub = @{ skuPartNumber = 'SPE_E3'; status = 'Enabled'; totalLicenses = 4; isTrial = 0 } }
        @{ Name = 'seat count absent'; Sub = @{ skuPartNumber = 'SPE_E3'; status = 'Enabled'; isTrial = $false } }
    ) {
        $map = New-PpMap -Subscriptions @($Sub)
        $map['SPE_E3'].UnclassifiedSubscriptions | Should -Be 1
        $map['SPE_E3'].PaidLicenses | Should -Be 0
        $map['SPE_E3'].TrialLicenses | Should -Be 0
    }
    It 'ignores an unclassified subscription that is not active' {
        $map = New-PpMap -Subscriptions @((New-PpSub -Seats 5), (New-PpSub -Seats 4 -Trial $null -Status 'Suspended'))
        $map['SPE_E3'].UnclassifiedSubscriptions | Should -Be 0
        $map['SPE_E3'].PaidLicenses | Should -Be 5
    }
    It 'keeps the earliest paid renewal apart from an earlier trial date, in either order' -ForEach @(@{ Order = 'paid first' }, @{ Order = 'trial first' }) {
        $paidLate = New-PpSub -Seats 5 -Next '2027-09-30T12:00:00Z'
        $paidSoon = New-PpSub -Seats 5 -Next '2027-06-30T12:00:00Z'
        $trial = New-PpSub -Seats 5 -Trial $true -Next '2027-01-15T12:00:00Z'
        $subs = if ($Order -eq 'paid first') { @($paidLate, $paidSoon, $trial) } else { @($trial, $paidSoon, $paidLate) }
        $map = New-PpMap -Subscriptions $subs
        $map['SPE_E3'].PaidNextLifecycle | Should -Match '^2027-06-30'
        $map['SPE_E3'].NextLifecycle | Should -Match '^2027-01-15' -Because 'CONTROL: the renewal alert still reads every active subscription'
    }
    It 'a new entry is not complete until the whole list was read' {
        $map = New-PpMap -Subscriptions @((New-PpSub -Seats 5)) -Incomplete
        $map['SPE_E3'].ListComplete | Should -BeFalse
    }
}

Describe 'Reading the subscription list' {
    It 'marks every entry complete after the last page' {
        InModuleScope SkuInventory {
            Mock Invoke-GraphWithRetry {
                if ($Uri -like '*page2*') { return @{ value = @(@{ skuPartNumber = 'B'; status = 'Enabled'; totalLicenses = 2; isTrial = $false }) } }
                @{ value = @(@{ skuPartNumber = 'A'; status = 'Enabled'; totalLicenses = 1; isTrial = $false }); '@odata.nextLink' = 'https://graph.microsoft.com/page2' }
            }
            $map = @{}
            Read-LoaSubscriptionLifecycle -Map $map
            @($map.Keys | Sort-Object) | Should -Be @('A', 'B')
            $map['A'].ListComplete | Should -BeTrue
            $map['B'].ListComplete | Should -BeTrue
        }
    }
    It 'leaves every entry incomplete when a later page fails, and passes the failure on' {
        InModuleScope SkuInventory {
            Mock Invoke-GraphWithRetry {
                if ($Uri -like '*page2*') { throw 'synthetic page failure' }
                @{ value = @(@{ skuPartNumber = 'A'; status = 'Enabled'; totalLicenses = 1; isTrial = $false }); '@odata.nextLink' = 'https://graph.microsoft.com/page2' }
            }
            $map = @{}
            { Read-LoaSubscriptionLifecycle -Map $map } | Should -Throw '*synthetic page failure*'
            $map['A'].ListComplete | Should -BeFalse
        }
    }
    It 'the collector reads the list through that function' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:ppRoot 'modules\SkuInventory.psm1'), [ref]$null, [ref]$null)
        $collector = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true)
        $calls = @($collector.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Read-LoaSubscriptionLifecycle' }, $true))
        $calls.Count | Should -Be 1
        $direct = @($collector.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-SubscriptionToLifecycleMap' }, $true))
        $direct.Count | Should -Be 0
    }
}

Describe 'Get-LoaPaidPool from the Graph inventory' {
    It '<Paid> paid, <Trial> trial, <Consumed> assigned: <Expected> paid seat(s) unassigned' -ForEach @(
        @{ Paid = 0; Trial = 25; Consumed = 0; Expected = 0; Excluded = 25 }
        @{ Paid = 25; Trial = 0; Consumed = 0; Expected = 25; Excluded = 0 }
        @{ Paid = 20; Trial = 5; Consumed = 17; Expected = 3; Excluded = 5 }
        @{ Paid = 20; Trial = 5; Consumed = 23; Expected = 0; Excluded = 2 }
        @{ Paid = 0; Trial = 25; Consumed = 25; Expected = 0; Excluded = 0 }
        @{ Paid = 25; Trial = 0; Consumed = 30; Expected = 0; Excluded = 0 }
    ) {
        $tenant = New-PpTenant -Paid $Paid -Trial $Trial -Consumed $Consumed
        $pool = Get-LoaPaidPool -Total ($Paid + $Trial) -Consumed $Consumed -Subscription $tenant.Inventory.LkpSubscription['SPE_E3']
        $pool.Split | Should -BeExactly 'Verified'
        $pool.Available | Should -Be ($Paid + $Trial - $Consumed)
        $pool.PaidAvailable | Should -Be $Expected
        $pool.NotCounted | Should -Be $Excluded
    }
    It 'counts seats in the Warning state on both sides of the reconciliation' {
        $map = New-PpMap -Subscriptions @((New-PpSub -Seats 20), (New-PpSub -Seats 5 -Status 'Warning'))
        $tenant = @{ Skus = @(New-PpSku -Total 25 -Warning 5 -Consumed 22); Inventory = @{ LkpSubscription = $map } }
        $tenant.Skus[0].PrepaidUnits.Warning | Should -Be 5 -Because 'non-vacuity: the licence holds Warning units'
        $row = @(Get-PpSummary -Tenant $tenant | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' })
        $row[0].Category | Should -BeExactly 'Microsoft 365 E3 (3/25 unassigned)'
    }
    It 'counts the paid seats of a licence whose trial has expired' {
        $map = New-PpMap -Subscriptions @((New-PpSub -Seats 20), (New-PpSub -Seats 25 -Trial $true -Status 'Suspended'))
        $pool = Get-LoaPaidPool -Total 20 -Consumed 17 -Subscription $map['SPE_E3']
        $pool.Split | Should -BeExactly 'Verified'
        $pool.PaidAvailable | Should -Be 3
        $pool.NotCounted | Should -Be 0
    }
    It 'counts nothing when the split is not shown: <Name>' -ForEach @(
        @{ Name = 'no subscription record'; Kind = 'none' }
        @{ Name = 'a page was missed'; Kind = 'incomplete' }
        @{ Name = 'an active subscription without a trial flag'; Kind = 'unclassified' }
        @{ Name = 'fewer subscription seats than the licence holds'; Kind = 'short' }
        @{ Name = 'more subscription seats than the licence holds'; Kind = 'long' }
        @{ Name = 'a trial flag with no seat split'; Kind = 'flagOnly' }
    ) {
        $entry = switch ($Kind) {
            'none' { $null }
            'incomplete' { (New-PpMap -Subscriptions @((New-PpSub -Seats 25)) -Incomplete)['SPE_E3'] }
            'unclassified' { (New-PpMap -Subscriptions @((New-PpSub -Seats 25), (New-PpSub -Seats 0 -Trial $null)))['SPE_E3'] }
            'short' { (New-PpMap -Subscriptions @((New-PpSub -Seats 24)))['SPE_E3'] }
            'long' { (New-PpMap -Subscriptions @((New-PpSub -Seats 26)))['SPE_E3'] }
            'flagOnly' { @{ Status = 'Enabled'; IsTrial = $false; TotalLicenses = 25; ListComplete = $true } }
        }
        $pool = Get-LoaPaidPool -Total 25 -Consumed 0 -Subscription $entry
        $pool.Split | Should -BeExactly 'Unverified'
        $pool.PaidAvailable | Should -Be 0
        $pool.NotCounted | Should -Be 25
        $pool.PaidSeats | Should -BeNullOrEmpty
    }
}

Describe 'Get-LoaPaidPool from an exported inventory row' {
    It 'reads the trial cell whatever its casing, as a re-saved file writes it' {
        (Get-LoaPaidPool -InventoryRow (New-PpRow @{ 'Is Trial' = 'FALSE' })).PaidAvailable | Should -Be 8
    }
    It 'an older export with a live subscription and no trial flag set counts every unassigned seat' -ForEach @(
        @{ Status = 'Enabled' }, @{ Status = 'Warning' }, @{ Status = 'Active' }
    ) {
        $pool = Get-LoaPaidPool -InventoryRow (New-PpRow @{ 'Subscription Status' = $Status })
        $pool.Split | Should -BeExactly 'AllPaidExport'
        $pool.PaidAvailable | Should -Be 8
        $pool.PaidRenewal | Should -BeExactly '15/01/2027'
    }
    It 'an older export that does not show the seats are paid counts nothing: <Name>' -ForEach @(
        @{ Name = 'trial flag set'; Cells = @{ 'Is Trial' = 'True' } }
        @{ Name = 'no subscription record'; Cells = @{ 'Subscription Status' = '' } }
        @{ Name = 'suspended subscription'; Cells = @{ 'Subscription Status' = 'Suspended' } }
        @{ Name = 'no trial column'; Cells = @{ 'Is Trial' = $null } }
        @{ Name = 'blank trial cell'; Cells = @{ 'Is Trial' = '' } }
        @{ Name = 'no status column'; Cells = @{ 'Subscription Status' = $null } }
    ) {
        $pool = Get-LoaPaidPool -InventoryRow (New-PpRow $Cells)
        $pool.Split | Should -BeExactly 'Unverified'
        $pool.PaidAvailable | Should -Be 0
        $pool.NotCounted | Should -Be 8
        $pool.PaidRenewal | Should -BeNullOrEmpty
    }
    It 'a verified split counts the paid part and takes the paid renewal date' {
        $pool = Get-LoaPaidPool -InventoryRow (New-PpRow @{ 'Is Trial' = 'True'; 'Seat Split' = 'Verified'; 'Paid Seats' = '20'; 'Trial Seats' = '5'; 'Paid Next Lifecycle Date' = '30/06/2027' })
        $pool.Split | Should -BeExactly 'Verified'
        $pool.PaidAvailable | Should -Be 3
        $pool.NotCounted | Should -Be 5
        $pool.PaidSeats | Should -Be 20
        $pool.TrialSeats | Should -Be 5
        $pool.PaidRenewal | Should -BeExactly '30/06/2027'
    }
    It 'a split column that does not hold up counts nothing: <Name>' -ForEach @(
        @{ Name = 'marked unverified'; Cells = @{ 'Seat Split' = 'Unverified'; 'Paid Seats' = ''; 'Trial Seats' = '' } }
        @{ Name = 'blank marker'; Cells = @{ 'Seat Split' = ''; 'Paid Seats' = '25'; 'Trial Seats' = '0' } }
        @{ Name = 'paid and trial do not add up'; Cells = @{ 'Seat Split' = 'Verified'; 'Paid Seats' = '20'; 'Trial Seats' = '4' } }
        @{ Name = 'blank paid seats'; Cells = @{ 'Seat Split' = 'Verified'; 'Paid Seats' = ''; 'Trial Seats' = '25' } }
        @{ Name = 'negative trial seats'; Cells = @{ 'Seat Split' = 'Verified'; 'Paid Seats' = '30'; 'Trial Seats' = '-5' } }
        @{ Name = 'available does not match the counts'; Cells = @{ 'Seat Split' = 'Verified'; 'Paid Seats' = '25'; 'Trial Seats' = '0'; 'Available' = '9' } }
        @{ Name = 'no total column'; Cells = @{ 'Seat Split' = 'Verified'; 'Paid Seats' = '25'; 'Trial Seats' = '0'; 'Total' = $null } }
    ) {
        $pool = Get-LoaPaidPool -InventoryRow (New-PpRow $Cells)
        $pool.Split | Should -BeExactly 'Unverified'
        $pool.PaidAvailable | Should -Be 0
    }
    It 'an oversubscribed licence counts nothing and nothing as left out' {
        $pool = Get-LoaPaidPool -InventoryRow (New-PpRow @{ ConsumedUnits = '28'; Available = '-3' })
        $pool.Available | Should -Be -3
        $pool.PaidAvailable | Should -Be 0
        $pool.NotCounted | Should -Be 0
    }
}

Describe 'The inventory CSV carries the split' {
    It 'writes the four columns last, and reading the file back gives the same pool' {
        $tenant = New-PpTenant -Paid 20 -Trial 5 -Consumed 17
        $rows = Export-PpInventory -Tenant $tenant -Folder (Join-Path $TestDrive 'inv-mixed')
        @($rows[0].PSObject.Properties.Name)[-5..-1] | Should -Be @('Retired', 'Paid Seats', 'Trial Seats', 'Seat Split', 'Paid Next Lifecycle Date')
        $rows[0].'Paid Seats' | Should -BeExactly '20'
        $rows[0].'Trial Seats' | Should -BeExactly '5'
        $rows[0].'Seat Split' | Should -BeExactly 'Verified'
        $rows[0].'Paid Next Lifecycle Date' | Should -BeExactly '30/06/2027'
        $rows[0].Available | Should -BeExactly '8' -Because 'CONTROL: the physical count stays'
        (Get-LoaPaidPool -InventoryRow $rows[0]).PaidAvailable | Should -Be 3
    }
    It 'writes blanks and Unverified when there is no subscription record' {
        $tenant = @{ Skus = @(New-PpSku -Total 25 -Consumed 0); Inventory = @{ LkpSubscription = @{} } }
        $rows = Export-PpInventory -Tenant $tenant -Folder (Join-Path $TestDrive 'inv-none')
        $rows[0].'Seat Split' | Should -BeExactly 'Unverified'
        $rows[0].'Paid Seats' | Should -BeExactly ''
        $rows[0].'Trial Seats' | Should -BeExactly ''
        $rows[0].'Paid Next Lifecycle Date' | Should -BeExactly ''
        (Get-LoaPaidPool -InventoryRow $rows[0]).PaidAvailable | Should -Be 0
    }
    It 'writes the paid date with slashes under a culture that separates dates with points' {
        $previous = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
            $rows = Export-PpInventory -Tenant (New-PpTenant -Paid 20 -Trial 5 -Consumed 17) -Folder (Join-Path $TestDrive 'inv-de')
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $previous }
        $rows[0].'Paid Next Lifecycle Date' | Should -BeExactly '30/06/2027'
    }
}

Describe 'The executive summary books the paid pool only' {
    It 'the price this file assumes' {
        Get-SkuMonthlyPrice 'SPE_E3' | Should -Be 39.67d
    }
    Context '25 unused trial seats and nothing else' {
        BeforeAll {
            $script:ppTrial = New-PpTenant -Paid 0 -Trial 25 -Consumed 0
            $script:ppTrialRows = Get-PpSummary -Tenant $script:ppTrial
        }
        It 'reports no spend and no optimization potential' {
            Get-PpOverview $script:ppTrialRows 'Total Annual M365 Spend' | Should -Be 0d
            Get-PpOverview $script:ppTrialRows 'Estimated Optimization Potential' | Should -Be 0d
        }
        It 'prints no pool row' {
            @($script:ppTrialRows | Where-Object Tier -eq 'Pool').Count | Should -Be 0
        }
        It 'keeps the 25 seats in the licence list' {
            @($script:ppTrialRows | Where-Object { $_.Category -eq 'Unassigned Licenses: Microsoft 365 E3 (25/25)' }).Count | Should -Be 1
        }
        It 'names the seats it did not count, with no amount' {
            $row = @($script:ppTrialRows | Where-Object Tier -eq 'Capacity')
            $row.Count | Should -Be 1
            $row[0].Category | Should -BeExactly 'Microsoft 365 E3: 25 unassigned seat(s) not counted as paid (the licence also has 25 trial seat(s))'
            $row[0].Users | Should -Be 25
            "$($row[0].'Annual Amount (EUR)')" | Should -BeExactly ''
        }
    }
    It '25 unused paid seats stay at 11,901.00 in spend, potential and pool' {
        $rows = Get-PpSummary -Tenant (New-PpTenant -Paid 25 -Trial 0 -Consumed 0)
        Get-PpOverview $rows 'Total Annual M365 Spend' | Should -Be 11901.00d
        Get-PpOverview $rows 'Estimated Optimization Potential' | Should -Be 11901.00d
        $pool = @($rows | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' })
        $pool[0].Category | Should -BeExactly 'Microsoft 365 E3 (25/25 unassigned)'
        @($rows | Where-Object Tier -eq 'Capacity').Count | Should -Be 0
    }
    It 'adds the 3 paid seats of a mixed licence to a user saving and a Rooms saving, once each' {
        $tenant = New-PpTenant -Paid 20 -Trial 5 -Consumed 17
        $tenant.Skus = @($tenant.Skus) + @(New-PpSku -Sku 'Microsoft_Teams_Rooms_Pro' -Total 3 -Consumed 3)
        $users = @(New-PpUserRow -Category 'Dormant' -Cost 476.04 -Savings 476.04 -Tags 'DORMANT' -Tier '1')
        $rows = Get-PpSummary -Tenant $tenant -Users $users
        $pool = @($rows | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' })
        $pool.Count | Should -Be 1
        $pool[0].Category | Should -BeExactly 'Microsoft 365 E3 (3/25 unassigned paid, 8 unassigned in all)'
        $pool[0].Users | Should -Be 3
        ConvertTo-StableDecimal $pool[0].'Annual Amount (EUR)' | Should -Be 1428.12d
        Get-PpOverview $rows 'Total Annual M365 Spend' | Should -Be 1904.16d
        Get-PpOverview $rows 'Estimated Optimization Potential' | Should -Be (476.04d + 1428.12d + 1249.20d)
    }
    It 'says the split could not be read when there is no subscription record' {
        $tenant = @{ Skus = @(New-PpSku -Total 25 -Consumed 17); Inventory = @{ LkpSubscription = @{} } }
        $row = @(Get-PpSummary -Tenant $tenant | Where-Object Tier -eq 'Capacity')
        $row[0].Category | Should -BeExactly 'Microsoft 365 E3: 8 unassigned seat(s) not counted as paid (paid and trial seats could not be told apart)'
    }

    It 'the text summary prints <Name>' -ForEach @(
        @{ Name = 'no pool block for trial seats'; Paid = 0; Trial = 25; Consumed = 0 }
        @{ Name = 'the paid part of a mixed licence'; Paid = 20; Trial = 5; Consumed = 17 }
    ) {
        $tenant = New-PpTenant -Paid $Paid -Trial $Trial -Consumed $Consumed
        $users = @(New-PpUserRow)
        $summary = Get-PpSummary -Tenant $tenant -Users $users
        $folder = Join-Path $TestDrive "txt-$Paid-$Trial"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $null = Export-OptimizationSummaryText -UserRows $users -SummaryRows $summary -OutputFolder $folder -Timestamp '20990101_000000' -SkuInventoryData $tenant.Inventory -SubscribedSkus $tenant.Skus
        $text = Get-Content -LiteralPath (Join-Path $folder 'M365_OptimizationSummary_20990101_000000.txt') -Raw -Encoding UTF8
        $physical = $Paid + $Trial - $Consumed
        $text | Should -Match ([regex]::Escape("UNASSIGNED LICENSES ($physical seats across 1 SKU(s)):"))
        $text | Should -Match ([regex]::Escape("Microsoft 365 E3: $physical/25 unassigned"))
        $text | Should -Match 'CAPACITY NOT COUNTED AS PAID:'
        if ($Paid -eq 0) {
            $text | Should -Not -Match 'TENANT POOL'
            $text | Should -Match ([regex]::Escape('Microsoft 365 E3: 25 seat(s) -- the licence also has 25 trial seat(s)'))
        } else {
            $amount = (1428.12d).ToString('N2')
            $text | Should -Match ([regex]::Escape("Microsoft 365 E3: 3/25 unassigned paid, 8 unassigned in all (12%) -- $([char]0x20AC)$amount/yr"))
            $text | Should -Match ([regex]::Escape('Microsoft 365 E3: 5 seat(s) -- the licence also has 5 trial seat(s)'))
            $text | Should -Match ([regex]::Escape('Note: The seats counted above are paid but unused.'))
            $text | Should -Not -Match 'Unassigned licenses are paid'
        }
    }
}

Describe 'The text summary through the Word report parser' {
    It 'reads <Name>' -ForEach @(
        @{ Name = 'the paid part of a mixed licence'; Paid = 20; Trial = 5; Consumed = 17; Seats = '3 paid of 8 / 25'; Amount = '1428.12' }
        @{ Name = 'a licence whose every seat is paid'; Paid = 25; Trial = 0; Consumed = 17; Seats = '8/25'; Amount = '3808.32' }
        @{ Name = 'no pool item for trial seats alone'; Paid = 0; Trial = 25; Consumed = 0; Seats = ''; Amount = '' }
    ) {
        $tenant = New-PpTenant -Paid $Paid -Trial $Trial -Consumed $Consumed
        $users = @(New-PpUserRow)
        $folder = Join-Path $TestDrive "word-$Paid-$Trial"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $previous = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::InvariantCulture
            $summary = Get-PpSummary -Tenant $tenant -Users $users
            $null = Export-OptimizationSummaryText -UserRows $users -SummaryRows $summary -OutputFolder $folder -Timestamp '20990101_000000' -SkuInventoryData $tenant.Inventory -SubscribedSkus $tenant.Skus
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $previous }
        $parsed = Read-PpTxt (Join-Path $folder 'M365_OptimizationSummary_20990101_000000.txt')
        $items = @($parsed.poolWaste.items)
        if (-not $Seats) { $items.Count | Should -Be 0; return }
        $items.Count | Should -Be 1
        $items[0].sku | Should -BeExactly 'Microsoft 365 E3'
        $items[0].seats | Should -BeExactly $Seats
        ($items[0].amount -replace '[^\d.]', '') | Should -BeExactly $Amount
    }
    It 'writes a licence name that carries a section word with a hyphen in the capacity block' {
        Mock -ModuleName SummaryEngine Resolve-SkuFriendlyName { 'Contacts Tier 1 Pack' }
        $tenant = New-PpTenant -Paid 0 -Trial 25 -Consumed 0
        $users = @(New-PpUserRow)
        $folder = Join-Path $TestDrive 'word-name'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $null = Export-OptimizationSummaryText -UserRows $users -SummaryRows (Get-PpSummary -Tenant $tenant -Users $users) -OutputFolder $folder -Timestamp '20990101_000000' -SkuInventoryData $tenant.Inventory -SubscribedSkus $tenant.Skus
        $text = Get-Content -LiteralPath (Join-Path $folder 'M365_OptimizationSummary_20990101_000000.txt') -Raw -Encoding UTF8
        $text | Should -Match ([regex]::Escape('Contacts Tier-1 Pack: 25 seat(s) -- the licence also has 25 trial seat(s)'))
    }
}

Describe 'The remediation plan trues down paid seats only' {
    It 'builds no true-down package for 25 unused trial seats' {
        $rows = Export-PpInventory -Tenant (New-PpTenant -Paid 0 -Trial 25 -Consumed 0) -Folder (Join-Path $TestDrive 'plan-trial')
        (Get-PpPoolPackage (Get-PpPlan $rows)).Count | Should -Be 0
    }
    It 'books the 3 paid seats of a mixed licence against the paid renewal date' {
        $rows = Export-PpInventory -Tenant (New-PpTenant -Paid 20 -Trial 5 -Consumed 17) -Folder (Join-Path $TestDrive 'plan-mixed')
        $rows[0].'Next Lifecycle Date' | Should -BeExactly '15/01/2027' -Because 'non-vacuity: the trial renews first'
        $package = Get-PpPoolPackage (Get-PpPlan $rows)
        $package.Count | Should -Be 1
        $package[0].SavingsEUR | Should -Be 1428.12d
        $package[0].Users[0].Dept | Should -BeExactly '3 paid of 8 seat(s)'
        $package[0].DeadlineDate | Should -BeExactly '30/06/2027'
    }
    It 'writes the plain seat count when every unassigned seat is paid' {
        $rows = Export-PpInventory -Tenant (New-PpTenant -Paid 25 -Trial 0 -Consumed 17) -Folder (Join-Path $TestDrive 'plan-paid')
        (Get-PpPoolPackage (Get-PpPlan $rows))[0].Users[0].Dept | Should -BeExactly '8 seat(s)'
    }
    It 'sorts a paid-of-all seat cell by the seats the row books' -Skip:(-not $script:ppHasNode) {
        $page = Get-Content -LiteralPath (Join-Path $script:ppRoot 'postprocess\M365-RemediationPlan.ps1') -Raw -Encoding UTF8
        $line = [regex]::Match($page, '(?m)^\s*var seatSort = .+;\s*$')
        $line.Success | Should -BeTrue
        $script = Join-Path $TestDrive 'seat-sort.js'
        $js = "var cells = ['3 paid of 8 seat(s)', '12 seat(s)', '0 paid of 5 seat(s)'];`nconsole.log(JSON.stringify(cells.map(function (c) { var u = { Dept: c };`n" + $line.Value + "`nreturn seatSort; })));"
        [System.IO.File]::WriteAllText($script, $js, [System.Text.UTF8Encoding]::new($false))
        $out = (& node $script | Out-String)
        $LASTEXITCODE | Should -Be 0
        @($out | ConvertFrom-Json) | Should -Be @('3', '12', '0')
    }
}

Describe 'The dashboard reads a paid-part pool row' {
    BeforeAll {
        $folder = Join-Path $TestDrive 'heatmap'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        # The dashboard reads the full account-row column set, so this one row comes from the production row builder.
        # The context is of the class Build-UserRow itself takes. This block used to re-import the class file by force. Once a process
        # has loaded more script files than PowerShell keeps in its script cache (a long CI shard), such a re-import gives the class a
        # new identity: Build-UserRow then refuses the context, and so does every later test file of the process.
        $contextType = (Get-Command Build-UserRow).Parameters['Context'].ParameterType
        $context = $contextType::new()
        $context.UPN = 'user@contoso.com'; $context.DisplayName = 'Synthetic user'; $context.AssignedSkus = 'SPE_E3'; $context.SkuList = @('SPE_E3'); $context.IsLicensed = $true
        $context.AnnualCost = 476.04d; $context.MonthlyCost = 39.67d; $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''
        $userRow = Build-UserRow -Context $context -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{ LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{} }
        @($userRow) | Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        $tenant = New-PpTenant -Paid 20 -Trial 5 -Consumed 17
        $null = Export-ExecutiveSummaryCsv -SummaryRows (Get-PpSummary -Tenant $tenant) -OutputFolder $folder -Timestamp '20990101_000000'
        & (Join-Path $script:ppRoot 'postprocess\M365-Heatmap.ps1') -OutputFolder $folder *> $null
        $script:ppHtml = Get-Content -LiteralPath (Get-ChildItem $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1).FullName -Raw -Encoding UTF8
    }
    It 'names the licence without the seat suffix and carries the paid amount' {
        $match = [regex]::Match($script:ppHtml, 'const POOL_SKUS\s*=\s*(\[.*\]);')
        $match.Success | Should -BeTrue
        $pool = @($match.Groups[1].Value | ConvertFrom-Json)
        $pool.Count | Should -Be 1
        $pool[0].sku | Should -BeExactly 'Microsoft 365 E3'
        $pool[0].unassigned | Should -Be 3
        $pool[0].inAll | Should -Be 8
        ConvertTo-StableDecimal $pool[0].waste | Should -Be 1428.12d
    }
    It 'prints 3 paid of 8 in the pool window, and a plain count for a licence counting every seat' -Skip:(-not $script:ppHasNode) {
        $functions = foreach ($name in 'poolSeats', 'showPoolModal') {
            $match = [regex]::Match($script:ppHtml, "function $name\([^)]*\) \{[\s\S]*?\r?\n\}")
            if (-not $match.Success) { throw "$name was not found in the rendered page" }
            $match.Value
        }
        $poolJson = [regex]::Match($script:ppHtml, 'const POOL_SKUS\s*=\s*(\[.*\]);').Groups[1].Value
        $js = "var box = { innerHTML: '' };`n" +
            "var document = { getElementById: function (id) { return id === 'modal-content' ? box : { classList: { add: function () {} } }; } };`n" +
            "function clearBackState() {}`nfunction escHtml(s) { return String(s); }`nfunction fmtEur(n) { return 'EUR ' + n; }`n" +
            "var POOL_SKUS = $poolJson;`nPOOL_SKUS.push({ sku: 'Plain', unassigned: 4, waste: 1 });`n" + ($functions -join "`n") + "`nshowPoolModal();`nconsole.log(box.innerHTML);"
        $script = Join-Path $TestDrive 'pool-modal.js'
        [System.IO.File]::WriteAllText($script, $js, [System.Text.UTF8Encoding]::new($false))
        $out = (& node $script | Out-String)
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match '>3 paid of 8</td>'
        $out | Should -Match '>4</td>'
    }
    It 'the per-licence window prints <Seats> for <Sku> and speaks only of the seats counted' -Skip:(-not $script:ppHasNode) -ForEach @(
        @{ Sku = 'Microsoft 365 E3'; Seats = '3 paid of 8' }
        @{ Sku = 'Plain'; Seats = '4' }
    ) {
        $functions = foreach ($name in 'poolSeats', 'showSkuCatModal') {
            $match = [regex]::Match($script:ppHtml, "function $name\([^)]*\) \{[\s\S]*?\r?\n\}")
            if (-not $match.Success) { throw "$name was not found in the rendered page" }
            $match.Value
        }
        $poolJson = [regex]::Match($script:ppHtml, 'const POOL_SKUS\s*=\s*(\[.*\]);').Groups[1].Value
        # A licence with no assigned cost has one segment, the unassigned one.
        $js = "var box = { innerHTML: '' };`n" +
            "var shell = { dataset: {}, style: {}, classList: { add: function () {} } };`n" +
            "var document = { getElementById: function (id) { return id === 'modal-content' ? box : shell; } };`n" +
            "var activeTileIdx;`nfunction clearBackState() {}`nfunction escHtml(s) { return String(s); }`nfunction fmtEur(n) { return 'EUR ' + n; }`n" +
            "var SKUS = [{ lic: '$Sku', waste: 100, cats: [] }];`n" +
            "var POOL_SKUS = $poolJson;`nPOOL_SKUS.push({ sku: 'Plain', unassigned: 4, waste: 1 });`n" + ($functions -join "`n") + "`nshowSkuCatModal(0, 0);`nconsole.log(box.innerHTML);"
        $script = Join-Path $TestDrive "sku-modal-$($Seats.Length).js"
        [System.IO.File]::WriteAllText($script, $js, [System.Text.UTF8Encoding]::new($false))
        $out = (& node $script | Out-String)
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match ">$Seats unassigned seats "
        $out | Should -Match ([regex]::Escape('The paid seats counted here are in the tenant pool and not assigned to any user.'))
        $out | Should -Not -Match 'These are paid license seats'
    }
    It 'the Word report reads the same seats from the page' {
        $result = Read-PpPoolSkus $script:ppHtml
        @($result.poolWaste.items).Count | Should -Be 1
        $result.poolWaste.items[0].seats | Should -BeExactly '3 paid of 8'
        $result.poolWaste.total | Should -BeExactly "$([char]0x20AC)1.428,12"
    }
    It 'does not send the reader to a trial date for the paid renewal' {
        $script:ppHtml | Should -Match ([regex]::Escape('check the renewal date of the paid subscription on the Your products page of the Microsoft 365 admin center'))
        $script:ppHtml | Should -Not -Match ([regex]::Escape('so note the renewal date in the Subscription Alerts panel'))
    }
}
