param($Tree,$Work,$Shape,$Digest,$Mode)
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$env:LOA_RUNTIME_HOST=''
. "$PSScriptRoot/Transfer.ps1"
$global:B1Stamps=@{}
$global:B1Evidence=@{}
try {
    foreach ($name in 'Helpers','ExoCollection','EntraCollection') {
        Import-Module "$Tree/modules/$name.psm1" -DisableNameChecking -Force
        if ((Get-Module $name).Path -ne [IO.Path]::GetFullPath("$Tree/modules/$name.psm1")) { throw "Wrong collector root for $name" }
    }
    . "$PSScriptRoot/Directory.ps1"
    $global:B1Directory = New-B1Directory $Shape -Readable:($Mode -eq 'Readable')
    $d=$global:B1Directory
    if ($Mode -like 'Guest-*') {
        . "$PSScriptRoot/GuestCaCases.ps1"
        $guestCase = $Mode.Substring(6)
        Set-GuestCaDirectory $d $guestCase
    }
    Assert-B1Fixture $d
    $global:B1Inventory=@{
        AllUPNs=$d.Users; SubscribedSkus=@(); SignInDataLoaded=$false; LkpMailboxType=@{}
        LkpUserObj=@{}; LkpSignIn=@{}; UserLicenseMap=@{}; UserDisabledPlansMap=@{}
        UserLicenseOffTokensMap=@{}; LkpMailboxPrimarySmtp=@{}; LkpSmtpToUpn=@{}
        IdToUpn=@{}; GroupLicenseInventory=@()
    }
    foreach ($upn in $d.Users) {
        $B1Inventory.LkpUserObj[$upn]=[pscustomobject]@{ UserType='Member' }
        $B1Inventory.LkpMailboxPrimarySmtp[$upn]=$upn
        $B1Inventory.LkpSmtpToUpn[$upn]=$upn
    }
    if ($Shape -like 'Routes*') { $B1Inventory.LkpUserObj[$d.Users[3]].UserType='Guest' }
    if ($Shape -in 'Roles','RoleFailure') {
        $B1Inventory.LkpUserObj[$d.Users[3]].UserType='Guest'
        $B1Inventory.IdToUpn[$d.Direct]=$d.Users[4]
    }
    # Helpers invokes its own local retry command, so intercept it inside that
    # module as well. The count still goes through the independent SDK seam.
    & (Get-Module Helpers) {
        function script:Invoke-GraphWithRetry {
            param($Method,$Uri,$Headers)
            Invoke-B1Reply $Method $Uri $Headers
        }
    }
    if (Get-Command Reset-LoaGroupMembershipState -ErrorAction SilentlyContinue) {
        Reset-LoaGroupMembershipState -Access $(if ($d.Consent) { 'Granted' } else { 'Missing' })
        foreach ($group in $d.Groups.Values) { Set-LoaGroupVisibility @{Id=$group.Key;Visibility=$group.Visibility} }
    }
    $warnings=[Collections.Generic.List[string]]::new()
    $exo=Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData $B1Inventory -SkippedWarnings $warnings
    $entra=Get-EntraData -SkuInventoryData $B1Inventory -SkippedWarnings $warnings
    if ($d.Unexpected.Count) { throw "Unexpected calls: $($d.Unexpected -join ',')" }
    if ($entra.AdminRolesLoaded -ne $d.AdminRolesLoaded -or $entra.AdminRolesComplete -ne $d.AdminRolesComplete -or !$entra.PimDataLoaded) { throw 'Baseline role evidence missing' }
    $global:B1Exo=Copy-B1Result $exo
    $global:B1Entra=Copy-B1Result $entra
    # Only the real builder decides what is missing. Compare the same seat
    # twice, varying just the Entra input, before loading the minimal recorder.
    . "$PSScriptRoot/Seats.ps1"
    Import-Module "$Tree/modules/UserContext.psm1" -DisableNameChecking
    if ((Get-Command Build-UserContext).Module.Path -ne [IO.Path]::GetFullPath("$Tree/modules/UserContext.psm1")) {
        throw 'Unexpected context builder'
    }
    $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog=Initialize-SkuData -ScriptRoot $Tree
    $global:B1Contexts=@{}
    for ($i=0; $i -lt $d.Users.Count; $i++) {
        $upn=$d.Users[$i]
        $spec=Get-B1Stack ($i+1) $Shape
        $neutral=(New-B1Seat -Upn $upn @spec).Ctx
        $real=(New-B1Seat -Upn $upn @spec -CollectedEntra $global:B1Entra).Ctx
        $markers=@($real.MissingDataSources | Where-Object { $_ -cnotin $neutral.MissingDataSources })
        if ($neutral.MissingDataSources.Count -or $neutral.MissingDataSourcesStr) { throw "Incomplete neutral reports at position $($i+1)" }
        if (($markers -join '; ') -cne $real.MissingDataSourcesStr) { throw 'Inconsistent product marker string' }
        $global:B1Contexts[$upn]=@{ User=$real; Markers=$markers }
    }
    Remove-Module UserContext
    Remove-Module EntraCollection,ExoCollection,Helpers

    # Load the unedited entry point in a private application directory. In
    # particular there is no connection module or SDK in this boundary.
    $app=Join-Path $Work app
    foreach ($folder in 'modules','scenarios','postprocess') {
        [void](New-Item "$app/$folder" -ItemType Directory -Force)
    }
    Copy-Item "$Tree/Invoke-M365LOA.ps1","$Tree/data" -Destination $app -Recurse
    foreach ($real in 'Helpers','Classes','AssessmentText','EntraCollection') {
        Copy-Item "$Tree/modules/$real.psm1" "$app/modules"
    }
    if (Test-Path "$Tree/modules/CaConsultantDiagnostics.psm1") {
        Copy-Item "$Tree/modules/CaConsultantDiagnostics.psm1" "$app/modules"
    }
    $modules=@{
        Connection=@'
function Connect-LOA { @{ TenantDisplayName='Fixture'; ExoConnected=$true; HiddenMembershipAccess=$(if ($global:B1Directory.Consent) {'Granted'} else {'Missing'}) } }
function Disconnect-MgGraph {}
function Restore-LOAPrivacySetting { $true }
'@
        GraphCollection='function Get-GraphReports { @{} }; function Build-ReportLookups { @{} }'
        AuditLogCollection='function Get-AuditLogDefaultResult { @{AuditLogProfile=@{}; Families=@{}; AuditLogLoaded=$false} }; function Get-AuditLogConfirmedFamilies { ,@() }'
        SkuInventory=@'
function Get-TenantSkuInventory {
    $module=Get-Module EntraCollection -All | Where-Object { $_.Path -eq (Join-Path $PSScriptRoot 'EntraCollection.psm1') }
    if ($module.Path -ne (Join-Path $PSScriptRoot 'EntraCollection.psm1')) { throw 'Wrong collector module' }
    # Alias precedence keeps all other exports (including the future mapper) real.
    Set-Alias -Name Get-EntraData -Value Get-B1CollectedEntra -Scope Global
    $global:B1Inventory
}
'@
        ExoCollection='function Get-ExoData { $global:B1Exo }'
        PstnCollection='function Get-PstnData { @{ UserPstnProfile=@{} } }'
        PbiActivityCollection='function Get-PbiData { @{} }'
        SignInLogCollection='function Get-NiCandidateUpns { ,@() }; function Get-SignInLogData { @{} }; function Get-AvdTenantEvidence { @{Loaded=$true; AppPresent=$false} }'
        ComplianceCollection='function Get-CompliancePosture { @{Loaded=$true; DlpPoliciesLoaded=$true; DlpReadState="Complete"; DlpPolicies=@()} }'
        ScenarioEngine=@'
function Import-Scenarios { ,@() }
function Invoke-Scenarios {
    param($Context,$TenantContext)
    $global:B1Tenant = $TenantContext
    ,@()
}
function Get-PrimaryCategory { 'No Findings' }
function Get-ScenarioErrorTotal { 0 }
function Reset-ScenarioErrorTotal {}
'@
        UserContext=@'
using module ./Classes.psm1
function Build-UserContext {
    param($UPN,$EntraData)
    $ctx=[UserContext]::new()
    $ctx.UPN=$UPN
    $record=$global:B1Contexts[$UPN]
    if (!$record) { throw 'Missing collected context' }
    $from=$record.User
    $ctx.IsSharedMailbox=$from.IsSharedMailbox
    if ($global:B1Directory.Shape -in 'Roles','RoleFailure') {
        foreach ($key in 'AdminRoles','AdminRolesDisplay','AdminPrivilegeLevel','IsAdmin','IsLowPrivAdmin') {
            $ctx.$key=$from.$key
        }
        $ctx.IsGuest=$UPN -eq $global:B1Directory.Users[3]
    }
    if ($global:B1Directory.Shape -like 'Routes*') { $ctx.IsGuest=$UPN -eq $global:B1Directory.Users[3] }
    $ctx.MissingDataSources=$record.Markers
    $ctx.MissingDataSourcesStr=$from.MissingDataSourcesStr
    $ctx
}
'@
        OutputWriter=@'
function Build-UserRow {
    param($Context)
    if (!$global:B1Tenant) { throw 'Missing tenant stamp' }
    if ($Context.PSObject.Properties['CaScopeEvidence']) {
        $view=Get-LoaCaEvidenceView $Context
        if ($view.Source -ne 'Mapped') { throw 'Legacy live mapping' }
        $global:B1Evidence.Add($Context.UPN,$view)
    }
    $global:B1Stamps.Add($Context.UPN,(Get-B1Stamp $Context $global:B1Tenant))
    $global:B1Tenant=$null
    [pscustomobject]@{ 'User Principal Name'=$Context.UPN; 'Assessment Category'='No Findings'; 'Assigned Licenses'='[UNLICENSED]'; 'Estimated Annual Savings (EUR)'=0 }
}
function Export-LicenseOptimizationCsv { param($OutputFolder) Join-Path $OutputFolder 'fixture.csv' }
function Export-SkuInventoryCsv {}
function Export-LicenseGroupsCsv {}
function Export-ServicePlanDetailCsv {}
function Export-CopilotTrendCsv {}
'@
        SummaryEngine=@'
function Build-ExecutiveSummary { ,@() }
function Export-ExecutiveSummaryCsv {}
function Export-OptimizationSummaryText {}
function Export-DeltaReport {}
'@
        ExcelWriter='function Export-LicenseOptimizationXlsx {}'
        ReportSnapshot='function New-LoaLiveSnapshot { @{Public=@{Notes=@()}} }; function Assert-LoaReportSet { @{} }'
        TagDisplay=''; SecureReports=''; RemediationText=''; RemediationEngine=''
    }
    foreach ($name in $modules.Keys) { Set-Content "$app/modules/$name.psm1" $modules[$name] }
    $global:B1Tenant=$null
    $global:B1Reads=0
    $global:B1Entry=[IO.Path]::GetFullPath("$app/Invoke-M365LOA.ps1")
    if ((Get-FileHash $B1Entry).Hash -ne (Get-FileHash "$Tree/Invoke-M365LOA.ps1").Hash) { throw 'Entry script changed' }
    function global:Get-B1CollectedEntra {
        $caller=(Get-PSCallStack)[1].ScriptName
        Assert-B1Origin $global:B1Entry $caller (++$global:B1Reads)
        $global:B1Entra
    }
    & "$app/Invoke-M365LOA.ps1" -OutputFolder "$Work/out" -SkipAuditLog -SkipPbiActivity -NoHeatmap -KeepHashedUPNs -OutputProfile Standard -AssessmentTextMode Legacy
    if ($global:B1Reads -ne 1 -or $d.Unexpected.Count) { throw 'Collector replay boundary was bypassed' }
    if ($B1Stamps.Count -ne $d.Users.Count) { throw "Wrong record count $($B1Stamps.Count)" }
    $results=[ordered]@{
        Positions=@(1..$d.Users.Count)
        Policies=@(foreach ($bucket in 'CaPoliciesScoped','CaPoliciesIncludeAll','RiskPoliciesScoped','RiskPoliciesIncludeAll') {
            foreach ($policy in $entra[$bucket]) {
                [ordered]@{
                    Kind=$bucket; Name=$policy.Name
                    Include=@($policy.IncludedUpns | Sort-Object)
                    Exclude=@($policy.ExcludedUpns | Sort-Object)
                    OpenInclude=$policy.IncludeRolesIncomplete; OpenExclude=$policy.ExcludeRolesIncomplete
                }
            }
        })
        Defender=@(foreach ($upn in $d.Users) { @($exo.MdoCoverageByUpn[$upn] | Sort-Object) -join ';' })
        Stamps=@(foreach ($upn in $d.Users) {
            if (!$B1Stamps.ContainsKey($upn)) { throw 'Missing position' }
            $B1Stamps[$upn]
        })
        Requests=$d.Requests; Pages=$d.Pages; Retries=$d.Retries
        RolesComplete=$entra.AdminRolesComplete; SafeLinksLoaded=$exo.MdoSafeLinksLoaded
    }
    if ($B1Evidence.Count) {
        if ($B1Evidence.Count -ne $d.Users.Count) { throw 'Incomplete evidence mapping' }
        $results.Views=@(foreach($account in $d.Users){ $B1Evidence[$account] })
    }
    if ($guestCase) {
        $results.GuestCase = $guestCase
        $results.ReadProof = Get-GuestCaReadProof $d $entra
    }
    $results | ConvertTo-Json -Depth 40 -WarningAction Stop | Set-Content "$Work/Map.json"
} catch {
    Write-Host $_.Exception.Message $_.ScriptStackTrace
    exit 1
}
