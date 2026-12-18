# WindowsAppUsageVeto.Tests.ps1 -- audit finding 40: a positive Windows signal in the M365 apps report
# vetoes 215-WindowsLicenseWaste.
#
# Before: Build-UserContext folded Windows and Mac app use into UsesDesktop, and 215 read only the
# activations report and the Teams device report. A user with Word on Windows and one Mac activation
# was priced as a Windows-licence removal (WIN10_PRO_ENT_SUB, 83.16 a year).
# Now: Build-UserContext also sets HasWindowsAppUsage from an explicit True/Yes in the aggregate Windows
# column or any per-app "(Windows)" column, and 215 treats it as Windows use. It can only veto.
#
# Driven from the Graph-shaped report row through Build-UserContext into the real scenario, so a change
# that reads only one column, or the flag but not in 215, fails here. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:skuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:s215 = Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
    $script:upn = 'user@contoso.com'
    $script:windowsPrice = [math]::Round((Get-SkuMonthlyPrice 'WIN10_PRO_ENT_SUB') * 12, 2)

    # A report row with every app/platform column present and "No", then the given columns set.
    function script:New-AppRow {
        param([hashtable]$Set = @{})
        $row = [ordered]@{ 'User Principal Name' = $script:upn; 'Windows' = 'No'; 'Mac' = 'No'; 'Mobile' = 'No'; 'Web' = 'No' }
        foreach ($app in 'Outlook', 'Word', 'Excel', 'PowerPoint', 'OneNote', 'Teams') {
            foreach ($platform in 'Windows', 'Mac', 'Mobile', 'Web') { $row["$app ($platform)"] = 'No' }
        }
        foreach ($key in $Set.Keys) { $row[$key] = $Set[$key] }
        [PSCustomObject]$row
    }

    function script:New-Context {
        param($AppRow, $TeamsDeviceRow)
        $lookups = @{
            ActiveUser = @{ $script:upn = [PSCustomObject]@{ 'User Principal Name' = $script:upn; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}
            ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        if ($AppRow) { $lookups.M365App[$script:upn] = $AppRow }
        if ($TeamsDeviceRow) { $lookups.TeamsDevice[$script:upn] = $TeamsDeviceRow }
        $sku = @{
            LkpUserObj = @{ $script:upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ $script:upn = 'WIN10_PRO_ENT_SUB' }
            UserDisabledPlansMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}
        }
        Build-UserContext -UPN $script:upn -Lookups $lookups -SkuInventoryData $sku `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:skuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
    }

    # The tenant side of 215: the activations report says Mac only, so the only thing that can stop the
    # removal is a Windows signal from somewhere else.
    function script:New-MacOnlyTenant {
        @{
            SkuData = $script:skuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{}
            Lookups = @{ Activations = @{ $script:upn = @([PSCustomObject]@{ 'Windows' = 0; 'Mac' = 1; 'iOS' = 0; 'Android' = 0 }) } }
        }
    }

    function script:Get-WindowsWaste {
        param($Context)
        @(Invoke-Scenarios -Scenarios @($script:s215) -Context $Context -TenantContext (New-MacOnlyTenant) | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' })
    }
}

Describe 'Finding 40 -- HasWindowsAppUsage comes only from an explicit Windows value in the apps report' {
    It 'is true for <Column> = <Value>' -ForEach @(
        @{ Column = 'Windows'; Value = 'Yes' }
        @{ Column = 'Windows'; Value = 'True' }
        @{ Column = 'Word (Windows)'; Value = 'Yes' }
        @{ Column = 'Outlook (Windows)'; Value = 'True' }
        @{ Column = 'Excel (Windows)'; Value = 'Yes' }
        @{ Column = 'PowerPoint (Windows)'; Value = 'Yes' }
        @{ Column = 'OneNote (Windows)'; Value = 'Yes' }
        @{ Column = 'Teams (Windows)'; Value = 'Yes' }
    ) {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ $Column = $Value })
        $ctx.HasWindowsAppUsage | Should -BeTrue
    }

    It 'stays false for a Mac-only row, whose desktop use still counts as UsesDesktop' {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ 'Word (Mac)' = 'Yes'; 'Mac' = 'Yes' })
        $ctx.UsesDesktop | Should -BeTrue
        $ctx.HasWindowsAppUsage | Should -BeFalse
    }

    It 'stays false for No, a missing column and an absent report' {
        (New-Context -AppRow (New-AppRow)).HasWindowsAppUsage | Should -BeFalse
        (New-Context -AppRow ([PSCustomObject]@{ 'User Principal Name' = $script:upn; 'Word (Mac)' = 'Yes' })).HasWindowsAppUsage | Should -BeFalse
        (New-Context -AppRow $null).HasWindowsAppUsage | Should -BeFalse
    }

    It 'ignores a Windows value that is not an affirmative one' {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ 'Word (Windows)' = 'Unknown'; 'Windows' = '' })
        $ctx.HasWindowsAppUsage | Should -BeFalse
    }
}

Describe 'Finding 40 -- 215 prices the Windows removal only without a Windows signal' {
    It 'CONTROL: a Mac-only row with complete measured feeds still books the Windows licence' {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ 'Word (Mac)' = 'Yes'; 'Mac' = 'Yes' })
        $r = Get-WindowsWaste -Context $ctx
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $script:windowsPrice
        $script:windowsPrice | Should -BeGreaterThan 0
    }

    It 'CONTROL: a row with no Windows column at all books it too (the flag only vetoes)' {
        $ctx = New-Context -AppRow ([PSCustomObject]@{ 'User Principal Name' = $script:upn; 'Word (Mac)' = 'Yes' })
        $r = Get-WindowsWaste -Context $ctx
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be $script:windowsPrice
    }

    It 'books nothing when only <Column> says Windows' -ForEach @(
        @{ Column = 'Word (Windows)' }
        @{ Column = 'Windows' }
        @{ Column = 'Outlook (Windows)' }
        @{ Column = 'Excel (Windows)' }
        @{ Column = 'PowerPoint (Windows)' }
        @{ Column = 'OneNote (Windows)' }
        @{ Column = 'Teams (Windows)' }
    ) {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ 'Mac' = 'Yes'; 'Word (Mac)' = 'Yes'; $Column = 'Yes' })
        Get-WindowsWaste -Context $ctx | Should -BeNullOrEmpty
    }

    It 'books nothing when the Teams device report says Windows (the existing signal still vetoes)' {
        $ctx = New-Context -AppRow (New-AppRow -Set @{ 'Mac' = 'Yes' }) -TeamsDeviceRow ([PSCustomObject]@{ 'User Principal Name' = $script:upn; 'Used Windows' = 'Yes' })
        Get-WindowsWaste -Context $ctx | Should -BeNullOrEmpty
    }
}
