# OverlapRemovalFixtures.ps1 -- shared kit for audit finding 33 (prove the group assignment can replace the direct one).
#
# Dot-sourced in BeforeAll by UserContext.Tests.ps1, Scenarios.Tests.ps1 and RemediationEngine.Tests.ps1. Every seat here goes through the REAL
# Build-UserContext from raw licenseAssignmentStates rows: no test sets ctx.RemovableDirectPartNums by hand, so a pin on a card or on a package is a
# pin on the whole chain (rows -> Get-LoaRemovableDirectLicense -> context -> scenario 281 -> CSV row -> Build-RemediationPlan).
#
# The tenant of the kit: two licences (sku-e3 = SPE_E3, sku-visio = VISIOCLIENT), three named groups and service-plan ids plan-1 / plan-2.
# A group id with no entry in the name cache ('grp-unnamed') is a group the run could not name.

if (-not (Get-Command Initialize-SkuData -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -DisableNameChecking }
if (-not (Get-Command Build-UserContext -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -DisableNameChecking }

# THE CATALOGUE IS THE CALLER'S WHERE IT HAS ONE. Initialize-SkuData replaces the catalogue object Helpers reads. A test file that keeps its own
# reference ($script:minimalSkuData) and edits a price through it would, after a second call here, be editing an object the module no longer reads:
# every price-guard test further down that file then fails. So a file that already initialised one hands it over in $script:orSkuData BEFORE
# dot-sourcing this kit, and only a file with none gets a fresh one.
if ($null -eq $script:orSkuData) { $script:orSkuData = Initialize-SkuData -ScriptRoot (Resolve-Path "$PSScriptRoot\..").Path -WarningAction SilentlyContinue }
$script:orUpn = 'user@contoso.com'
$script:orGroupNames = @{ 'grp-a' = 'LIC-E3-A'; 'grp-b' = 'LIC-E3-B'; 'grp-v' = 'LIC-Visio'; 'grp-a-twin' = 'LIC-E3-A' }

# One licenseAssignmentStates row. -Disabled is the row's disabledPlans list (an explicit empty list by default: "nothing is switched off").
# -NoPlans leaves the property out altogether: the row states nothing about its plans.
function script:New-OrRow {
    param(
        [Parameter(Mandatory)][string]$Sku,
        [string]$Group,
        [string]$State = 'Active',
        [string]$ErrorCode = 'None',
        [string[]]$Disabled = @(),
        [switch]$NoPlans,
        [switch]$NoState
    )
    $row = @{ skuId = $Sku; assignedByGroup = $(if ($Group) { $Group } else { $null }); error = $ErrorCode }
    if (-not $NoState) { $row.state = $State }
    if (-not $NoPlans) { $row.disabledPlans = [string[]]@($Disabled) }
    return $row
}

# The seat the rows describe, through the real Build-UserContext.
function script:New-OrContext {
    param([object[]]$Rows, [string]$Skus = 'SPE_E3', [bool]$AccountEnabled = $true)
    $lookups = @{
        ActiveUser = @{ $script:orUpn = [PSCustomObject]@{ 'User Principal Name' = $script:orUpn; 'Is Deleted' = 'False' } }
        M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}
        SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
        TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
    }
    $inventory = @{
        LkpUserObj = @{ $script:orUpn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $AccountEnabled } }
        UserLicenseMap = @{ $script:orUpn = $Skus }
        UserDisabledPlansMap = @{}
        LkpSignIn = @{}; SignInDataLoaded = $true
        LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
        LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
        LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}
        LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
        HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        LkpLicAssignment = @{}
        SkuIdToPartNumber = @{ 'sku-e3' = 'SPE_E3'; 'sku-visio' = 'VISIOCLIENT' }
        GroupNameCache = $script:orGroupNames.Clone()
    }
    if ($null -ne $Rows) { $inventory.LkpLicAssignment[$script:orUpn] = @($Rows) }
    $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
    return Build-UserContext -UPN $script:orUpn -Lookups $lookups -SkuInventoryData $inventory `
        -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
        -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
        -SkuData $script:orSkuData -Thresholds $thresholds -Now ([datetime]::new(2026, 12, 18, 12, 0, 0, [System.DateTimeKind]::Utc))
}

# The named seats of the finding. Each is the rows only; what they must give is pinned in the test files.
function script:Get-OrCaseRows {
    param([Parameter(Mandatory)][string]$Name)
    switch ($Name) {
        # Direct Active E3 beside a group leg in Error: the direct assignment is the only working one.
        'GroupError'            { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -State 'Error' -ErrorCode 'DependencyViolation')) }
        # The same seat with ONLY the group leg changed to Active.
        'GroupActive'           { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a')) }
        # The direct leg failed; a healthy group covers its whole configured intent.
        'DirectErrorCovered'    { return @((New-OrRow 'sku-e3' -State 'Error' -ErrorCode 'CountViolation'), (New-OrRow 'sku-e3' -Group 'grp-a')) }
        # The direct leg failed and does not state its disabled plans: its intent is unknown.
        'DirectErrorNoEvidence' { return @((New-OrRow 'sku-e3' -State 'Error' -ErrorCode 'CountViolation' -NoPlans), (New-OrRow 'sku-e3' -Group 'grp-a')) }
        'GroupActiveWithError'  { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -State 'ActiveWithError' -ErrorCode 'MutuallyExclusiveViolation')) }
        # The group switches off a plan the direct assignment enables.
        'GroupDisablesExtra'    { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -Disabled 'plan-1')) }
        'EqualDisabledSets'     { return @((New-OrRow 'sku-e3' -Disabled 'plan-1'), (New-OrRow 'sku-e3' -Group 'grp-a' -Disabled 'plan-1')) }
        # Each group switches off a different plan: together they keep both.
        'TwoComplementary'      { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -Disabled 'plan-1'), (New-OrRow 'sku-e3' -Group 'grp-b' -Disabled 'plan-2')) }
        # The same joint cover by two groups that share one display name.
        'TwoSameName'           { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -Disabled 'plan-1'), (New-OrRow 'sku-e3' -Group 'grp-a-twin' -Disabled 'plan-2')) }
        # Two removable licences, each kept by one group alone.
        'TwoSingleGroups'       { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a'), (New-OrRow 'sku-visio'), (New-OrRow 'sku-visio' -Group 'grp-v')) }
        # E3 is safe (healthy covering group); Visio is not (its group leg is in Error).
        'SafePlusUnsafe'        { return @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a'), (New-OrRow 'sku-visio'), (New-OrRow 'sku-visio' -Group 'grp-v' -State 'Error' -ErrorCode 'DependencyViolation')) }
        # Rows as tests wrote them before the finding: no disabledPlans property anywhere.
        'NoEvidence'            { return @((New-OrRow 'sku-e3' -NoPlans), (New-OrRow 'sku-e3' -Group 'grp-a' -NoPlans)) }
        default                 { throw "unknown overlap case '$Name'" }
    }
}

function script:Get-OrCaseSkus {
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -in @('SafePlusUnsafe', 'TwoSingleGroups')) { return 'SPE_E3; VISIOCLIENT' }
    return 'SPE_E3'
}

function script:New-OrCaseContext {
    param([Parameter(Mandatory)][string]$Name, [bool]$AccountEnabled = $true)
    return New-OrContext -Rows (Get-OrCaseRows $Name) -Skus (Get-OrCaseSkus $Name) -AccountEnabled $AccountEnabled
}
