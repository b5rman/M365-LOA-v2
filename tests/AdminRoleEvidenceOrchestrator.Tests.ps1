# AdminRoleEvidenceOrchestrator.Tests.ps1 -- audit finding 07: the orchestrator's own Conditional Access computation, through its real entry point.
#
# Get-EntraData marks a policy whose included or excluded ROLE has holders nobody could read (IncludeRolesIncomplete / ExcludeRolesIncomplete).
# The orchestrator turns the four policy lists into each account's policy names before the per-user loop. This file runs the real
# Invoke-M365LOA.ps1 and the real Helpers.psm1 in a child pwsh from a copy in TestDrive, with a stand-in for every other module (the pattern of
# tests/PrivacyCloseOut.Tests.ps1): the collector stand-in returns the policy lists a test wrote, the row-builder stand-in records what the
# orchestrator set on each account. No test reaches a service. A new module function the orchestrator calls on its main path needs a stand-in
# here as it does there.
#
# Three scope states per policy and account: confirmed in scope (the policy is named), confirmed out of scope (not named, no token), unknown
# (not named, and the account carries the token 'EntraCARoles' or 'EntraRiskCARoles' so that no reader takes the missing name for "no policy").

Describe 'Finding 07 orchestrator: a role-based policy scope that is not fully known' {
    BeforeAll {
        $script:repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:work = Join-Path $TestDrive 'rolescope'
        $script:app = Join-Path $script:work 'app'
        $script:stubs = Join-Path $script:work 'psmodules'
        $script:runner = Join-Path $script:work 'run.ps1'
        foreach ($folder in (Join-Path $script:app 'modules'), (Join-Path $script:app 'scenarios'), (Join-Path $script:app 'postprocess'), $script:stubs) {
            [void](New-Item -ItemType Directory -Path $folder -Force)
        }
        Copy-Item -LiteralPath (Join-Path $script:repo 'Invoke-M365LOA.ps1') -Destination $script:app
        Copy-Item -LiteralPath (Join-Path $script:repo 'data') -Destination $script:app -Recurse
        foreach ($real in 'Classes.psm1', 'Connection.psm1', 'Helpers.psm1', 'AssessmentText.psm1') {
            Copy-Item -LiteralPath (Join-Path $script:repo "modules\$real") -Destination (Join-Path $script:app 'modules')
        }
        '{"ClientId":"app-id","TenantId":"contoso-tenant","CertificateThumbprint":"thumbprint"}' |
            Set-Content -LiteralPath (Join-Path $script:app 'LOA-Connection.json')

        # The stand-ins for the orchestrator's other modules (the set tests/PrivacyCloseOut.Tests.ps1 uses, with its own tenant, collector answer,
        # context and row builder).
        $appModules = @{
            ScenarioEngine          = @'
function Import-Scenarios { , @() }
function Invoke-Scenarios { , @() }
function Get-PrimaryCategory { 'No Findings' }
function Get-ScenarioErrorTotal { 0 }
function Reset-ScenarioErrorTotal { }
'@
            GraphCollection         = @'
function Get-GraphReports { if ($env:LOA_STUB_FAIL -eq 'collection') { throw 'stub: usage report collection failed' }; @{} }
function Build-ReportLookups { @{} }
'@
            PstnCollection          = 'function Get-PstnData { @{ UserPstnProfile = @{} } }'
            PbiActivityCollection   = 'function Get-PbiData { @{} }'
            SignInLogCollection     = @'
function Get-NiCandidateUpns { , @() }
function Get-SignInLogData { @{} }
function Get-AvdTenantEvidence { @{ Family = 'AvdEvidence'; Loaded = $false; FailureReason = 'NotRun' } }
'@
            AuditLogCollection      = @'
function Get-AuditLogDefaultResult { @{ AuditLogProfile = @{}; Families = @{}; AuditLogLoaded = $false } }
function Get-AuditLogConfirmedFamilies { , @() }
function Start-AuditLogQueries { @{ Submitted = $false } }
function Complete-AuditLogQueries { Get-AuditLogDefaultResult }
'@
            SkuInventory = @'
function Get-TenantSkuInventory {
    $upns = @('plain@contoso.com', 'admin@contoso.com', 'excluded@contoso.com', 'guest_fabrikam.com#EXT#@contoso.com')
    $users = @{}
    foreach ($upn in $upns) { $users[$upn] = [pscustomobject]@{ UserType = $(if ($upn -like '*#EXT#*') { 'Guest' } else { 'Member' }) } }
    @{
        AllUPNs = $upns; SubscribedSkus = @(); SignInDataLoaded = $false; LkpMailboxType = @{}; LkpUserObj = $users; LkpSignIn = @{}
        UserLicenseMap = @{}; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}; LkpMailboxPrimarySmtp = @{}; GroupLicenseInventory = @()
    }
}
'@
            ExoCollection           = @'
function Get-ExoData { @{} }
function Get-UnifiedAuditLogIngestionState { }
'@
            CaConsultantDiagnostics = 'function Get-LoaCaDiagnosticIssue {}'
            EntraCollection = @'
function Get-EntraData {
    # The collector's answer as the test wrote it: four policy lists whose entries carry the scope sets and the two role-completeness flags.
    $spec = Get-Content -LiteralPath $env:LOA_F07_ENTRA -Raw | ConvertFrom-Json -AsHashtable
    $data = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = [bool]$spec.AdminRolesComplete; CaDataLoaded = $true; PimDataLoaded = $true }
    foreach ($list in 'CaPoliciesIncludeAll', 'CaPoliciesScoped', 'RiskPoliciesIncludeAll', 'RiskPoliciesScoped') {
        $entries = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($policy in @($spec[$list])) {
            if ($null -eq $policy) { continue }
            $entry = @{ Name = [string]$policy.Name; IncludesGuests = $false; ExcludesGuests = [bool]$policy.ExcludesGuests
                IncludeRolesIncomplete = [bool]$policy.IncludeRolesIncomplete; ExcludeRolesIncomplete = [bool]$policy.ExcludeRolesIncomplete }
            foreach ($side in 'IncludedUpns', 'ExcludedUpns') {
                $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($upn in @($policy[$side])) { if ($upn) { [void]$set.Add([string]$upn) } }
                $entry[$side] = $set
            }
            if ($list -like '*IncludeAll') { $entry.Remove('IncludedUpns') }
            $entries.Add($entry)
        }
        $data[$list] = $entries
    }
    $data
}
'@
            ComplianceCollection    = 'function Get-CompliancePosture { @{ Loaded = $false } }'
            UserContext = @'
using module .\Classes.psm1
function Build-UserContext {
    param([string]$UPN)
    $context = [UserContext]::new()
    $context.UPN = $UPN
    $context.MissingDataSources = @()
    $context
}
'@
            OutputWriter = @'
function Build-UserRow {
    param($Context)
    # What the orchestrator handed the row builder for this account: the policy names, the scoped flags and the missing-data tokens.
    $seen = [ordered]@{
        Upn = $Context.UPN; Ca = [string]$Context.CaPolicies; Risk = [string]$Context.RiskPolicies
        ScopedCa = [bool]$Context.MatchedScopedCaPolicy; ScopedRisk = [bool]$Context.MatchedScopedRiskPolicy
        Missing = @($Context.MissingDataSources); MissingText = [string]$Context.MissingDataSourcesStr
    }
    Add-Content -LiteralPath $env:LOA_F07_OUT -Value ($seen | ConvertTo-Json -Compress)
    [pscustomobject]@{ 'User Principal Name' = $Context.UPN; 'Assessment Category' = 'No Findings'; 'Assigned Licenses' = '[UNLICENSED]'; 'Estimated Annual Savings (EUR)' = 0 }
}
function Export-LicenseOptimizationCsv {
    param($Rows, [string]$OutputFolder, [string]$Timestamp)
    Join-Path $OutputFolder "M365_LicenseOptimization_$Timestamp.csv"
}
function Export-SkuInventoryCsv { }
function Export-LicenseGroupsCsv { }
function Export-ServicePlanDetailCsv { }
function Export-CopilotTrendCsv { }
'@
            SummaryEngine           = @'
function Build-ExecutiveSummary { , @() }
function Export-ExecutiveSummaryCsv { }
function Export-OptimizationSummaryText { }
function Export-DeltaReport { }
'@
            ExcelWriter             = 'function Export-LicenseOptimizationXlsx { }'
            TagDisplay              = ''
            RemediationText         = ''
            RemediationEngine       = ''
            ReportSnapshot          = @'
function New-LoaLiveSnapshot { @{Public=@{Notes=@()}} }
function Assert-LoaReportSet {
    if ($env:LOA_STUB_FAIL -eq 'validation') { throw 'stub: unreconciled amounts' }
    @{}
}
function Add-LoaReportWorkbookView {}
'@
            SecureReports           = @'
function New-LoaSecureOutputContext {
    param([string]$OutputFolder, [string]$ScriptRoot)
    [void](New-Item -ItemType Directory -Path $OutputFolder -Force)
    @{ RunFolder = $OutputFolder; DeliverablesFolder = $OutputFolder; OutputFolder = $OutputFolder; Errors = [System.Collections.Generic.List[string]]::new() }
}
function Invoke-LoaSecureReports {
    param($Context)
    if ($env:LOA_STUB_FAIL -eq 'deliverable') { $Context.Errors.Add('stub: customer workbook failed') }
}
'@
        }
        # Run the product mapper. Only the collection boundary is replaced.
        $source = Get-Content -Raw (Join-Path $script:repo 'modules/EntraCollection.psm1')
        $appModules.EntraCollection = $source + [Environment]::NewLine + $appModules.EntraCollection
        foreach ($name in $appModules.Keys) { $appModules[$name] | Set-Content -LiteralPath (Join-Path $script:app "modules\$name.psm1") }
        # The Standard profile's one stand-in deliverable: the Word assessment, which fails on request.
        'param($OutputFolder, $CustomerName, $SummaryFile) if ($env:LOA_STUB_FAIL -eq ''deliverable'') { throw ''stub: Word assessment failed'' }' |
            Set-Content -LiteralPath (Join-Path $script:app 'postprocess\M365-AssessmentDoc.ps1')

        foreach ($name in $appModules.Keys) { $appModules[$name] | Set-Content -LiteralPath (Join-Path $script:app "modules\$name.psm1") }
        'param($OutputFolder, $CustomerName, $SummaryFile)' | Set-Content -LiteralPath (Join-Path $script:app 'postprocess\M365-AssessmentDoc.ps1')

        # The Graph SDK stand-in. The runs pass -KeepHashedUPNs, so the report privacy setting is neither read nor written: any request is an error.
        $stubModules = @{
            'Microsoft.Graph.Authentication'               = @'
function Connect-MgGraph { param($ClientId, $TenantId, $CertificateThumbprint, [switch]$NoWelcome) }
function Get-MgContext { [pscustomobject]@{ TenantId = 'contoso-tenant' } }
function Disconnect-MgGraph { [CmdletBinding()] param() }
function Invoke-MgGraphRequest { [CmdletBinding()] param([string]$Method, [string]$Uri, [string]$Body, [string]$ContentType) throw "unexpected Graph request: $Method $Uri" }
'@
            'Microsoft.Graph.Users'                        = ''
            'Microsoft.Graph.Reports'                      = ''
            'Microsoft.Graph.Identity.DirectoryManagement' = 'function Get-MgOrganization { [pscustomobject]@{ DisplayName = ''Contoso''; VerifiedDomains = @() } }'
            'ImportExcel'                                  = @'
function Open-ExcelPackage {
    $package = [pscustomobject]@{}
    $package | Add-Member ScriptMethod Save {}
    $package | Add-Member ScriptMethod Dispose {}
    $package
}
'@
        }
        foreach ($name in $stubModules.Keys) {
            [void](New-Item -ItemType Directory -Path (Join-Path $script:stubs $name) -Force)
            $stubModules[$name] | Set-Content -LiteralPath (Join-Path $script:stubs "$name\$name.psm1")
        }

        @'
param([string]$App, [string]$Stubs, [string]$Run)
$PSStyle.OutputRendering = 'PlainText'
$env:PSModulePath = $Stubs + [IO.Path]::PathSeparator + $env:PSModulePath
foreach ($name in 'Microsoft.Graph.Authentication', 'Microsoft.Graph.Users', 'Microsoft.Graph.Reports', 'Microsoft.Graph.Identity.DirectoryManagement', 'ImportExcel') {
    Import-Module (Join-Path $Stubs "$name\$name.psm1") -Global -Force
}
$graph = (Get-Command Invoke-MgGraphRequest).Module
if ($null -eq $graph -or -not $graph.ModuleBase.StartsWith($Stubs, [StringComparison]::OrdinalIgnoreCase)) { throw 'The Graph stand-in is not the module in use.' }
function global:Disconnect-ExchangeOnline { [CmdletBinding(SupportsShouldProcess)] param() }
try {
    & (Join-Path $App 'Invoke-M365LOA.ps1') -OutputFolder (Join-Path $Run 'output') -SkipEXO -SkipAuditLog -SkipPbiActivity -NoHeatmap -KeepHashedUPNs -OutputProfile Standard
} catch {
    Write-Host "THREW: $($_.Exception.Message)"
    exit 1
}
exit 0
'@ | Set-Content -LiteralPath $script:runner

        $script:runNumber = 0
        function script:New-RolePolicy {
            param([string]$Name, [string[]]$Included = @(), [string[]]$Excluded = @(), [switch]$IncludeOpen, [switch]$ExcludeOpen, [switch]$ExcludesGuests)
            return @{ Name = $Name; IncludedUpns = $Included; ExcludedUpns = $Excluded; IncludeRolesIncomplete = [bool]$IncludeOpen; ExcludeRolesIncomplete = [bool]$ExcludeOpen; ExcludesGuests = [bool]$ExcludesGuests }
        }
        # One run of the orchestrator over the four accounts of the stand-in tenant. Returns what each account's context held, by short name.
        function script:Invoke-RoleScopeRun {
            param([object[]]$CaAll = @(), [object[]]$CaScoped = @(), [object[]]$RiskAll = @(), [object[]]$RiskScoped = @(), [bool]$RolesComplete = $false)
            $script:runNumber++
            $run = Join-Path $script:work "run$($script:runNumber)"
            [void](New-Item -ItemType Directory -Path $run -Force)
            $entraFile = Join-Path $run 'entra.json'
            $seenFile = Join-Path $run 'seen.jsonl'
            [void](New-Item -ItemType File -Path $seenFile -Force)
            @{ AdminRolesComplete = $RolesComplete; CaPoliciesIncludeAll = @($CaAll); CaPoliciesScoped = @($CaScoped); RiskPoliciesIncludeAll = @($RiskAll); RiskPoliciesScoped = @($RiskScoped) } |
                ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $entraFile

            $start = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh'))
            foreach ($argument in '-NoProfile', '-NonInteractive', '-File', $script:runner, '-App', $script:app, '-Stubs', $script:stubs, '-Run', $run) { $start.ArgumentList.Add($argument) }
            $start.WorkingDirectory = $script:app
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.UseShellExecute = $false
            $start.Environment['LOA_F07_ENTRA'] = $entraFile
            $start.Environment['LOA_F07_OUT'] = $seenFile
            $start.Environment['LOA_STUB_FAIL'] = ''
            [void]$start.Environment.Remove('LOA_OUTPUT_PROFILE')
            [void]$start.Environment.Remove('LOA_RUNTIME_HOST')
            [void]$start.Environment.Remove('LOA_DISTRIBUTION_ROOT')
            $process = [System.Diagnostics.Process]::Start($start)
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(120000)) { $process.Kill($true); throw 'The orchestrator run did not end within 120 seconds.' }
            $process.WaitForExit()
            $output = $stdout.Result + "`n" + $stderr.Result
            if ($process.ExitCode -ne 0) { throw "the orchestrator run failed (exit $($process.ExitCode)): $output" }
            $accounts = @{}
            foreach ($line in @(Get-Content -LiteralPath $seenFile | Where-Object { $_ })) {
                $seen = $line | ConvertFrom-Json
                $accounts[($seen.Upn -replace '@.*$', '' -replace '_.*$', '')] = $seen
            }
            if ($accounts.Count -ne 4) { throw "expected the four accounts of the stand-in tenant, the row builder saw $($accounts.Count): $output" }
            return @{ Accounts = $accounts; Text = ($output -replace '\s+', ' ') }
        }
        function script:Get-RoleTokens { param($Account) return @($Account.Missing | Where-Object { $_ -in 'EntraCARoles', 'EntraRiskCARoles' } | Sort-Object) }
        $script:runWarning = 'Admin role evidence incomplete - (\d+) account\(s\) could not be confirmed'

        # The runs, each made once.
        $script:complete = Invoke-RoleScopeRun -RolesComplete $true `
            -CaScoped (New-RolePolicy 'Admins MFA' -Included 'admin@contoso.com') `
            -CaAll (New-RolePolicy 'Everyone but admins' -Excluded 'admin@contoso.com') `
            -RiskScoped (New-RolePolicy 'Admins risk' -Included 'admin@contoso.com')
        $script:includeOpen = Invoke-RoleScopeRun `
            -CaScoped (New-RolePolicy 'Admins MFA' -Included 'admin@contoso.com' -Excluded 'excluded@contoso.com' -IncludeOpen -ExcludesGuests) `
            -RiskScoped (New-RolePolicy 'Admins risk' -Included 'admin@contoso.com' -Excluded 'excluded@contoso.com' -IncludeOpen)
        $script:excludeOpen = Invoke-RoleScopeRun `
            -CaAll (New-RolePolicy 'Everyone but admins' -Excluded 'excluded@contoso.com' -ExcludeOpen) `
            -RiskAll (New-RolePolicy 'Risk but admins' -Excluded 'excluded@contoso.com' -ExcludeOpen -ExcludesGuests) `
            -CaScoped (New-RolePolicy 'Named people' -Included 'admin@contoso.com' -ExcludeOpen)
        $script:overlap = Invoke-RoleScopeRun `
            -CaAll (New-RolePolicy 'Everyone') `
            -CaScoped (New-RolePolicy 'Admins MFA' -Included 'admin@contoso.com' -IncludeOpen)
    }

    Context '(control) every role read completely' {
        It 'names each policy for the accounts in its scope and writes no token and no run warning' {
            $accounts = $script:complete.Accounts
            $accounts.admin.Ca | Should -BeExactly 'Admins MFA'
            $accounts.admin.Risk | Should -BeExactly 'Admins risk'
            $accounts.admin.ScopedCa | Should -BeExactly $true
            foreach ($name in 'plain', 'excluded', 'guest') {
                $accounts[$name].Ca | Should -BeExactly 'Everyone but admins' -Because $name
                $accounts[$name].Risk | Should -BeExactly '' -Because $name
            }
            foreach ($name in $accounts.Keys) { (Get-RoleTokens $accounts[$name]).Count | Should -Be 0 -Because $name }
            $script:complete.Text | Should -Not -Match 'Admin role evidence incomplete'
        }
    }

    Context 'a policy that includes a role whose holders are not all known' {
        It 'stays named for the holder that was read' {
            $admin = $script:includeOpen.Accounts.admin
            $admin.Ca | Should -BeExactly 'Admins MFA'
            $admin.Risk | Should -BeExactly 'Admins risk'
            (Get-RoleTokens $admin).Count | Should -Be 0
        }
        It 'is not named for an account that may hold the role, which carries the token of each kind instead' {
            $plain = $script:includeOpen.Accounts.plain
            $plain.Ca | Should -BeExactly ''
            $plain.Risk | Should -BeExactly ''
            $plain.ScopedCa | Should -BeExactly $false
            (Get-RoleTokens $plain) | Should -Be @('EntraCARoles', 'EntraRiskCARoles')
            @($plain.MissingText -split ';\s*') | Should -Contain 'EntraCARoles'
        }
        It 'leaves a confirmed exclusion confirmed: no name and no token' {
            $excluded = $script:includeOpen.Accounts.excluded
            $excluded.Ca | Should -BeExactly ''
            (Get-RoleTokens $excluded).Count | Should -Be 0
        }
        It 'leaves a guest out of a policy that excludes guests, and in doubt on the one that does not' {
            (Get-RoleTokens $script:includeOpen.Accounts.guest) | Should -Be @('EntraRiskCARoles')
        }
        It 'says so once at the end of the run, with the number of accounts' {
            $script:includeOpen.Text -match $script:runWarning | Should -BeTrue
            $Matches[1] | Should -BeExactly '2' -Because 'the plain account and the guest; the holder and the excluded account are settled'
            $script:includeOpen.Text | Should -Match 'were withheld, so this run understates the optimization potential'
        }
    }

    Context 'a policy that excludes a role whose holders are not all known' {
        It 'is named for nobody it could exclude, on an all-users policy and on a scoped one' {
            $accounts = $script:excludeOpen.Accounts
            foreach ($name in 'plain', 'admin', 'guest') { $accounts[$name].Ca | Should -BeExactly '' -Because $name }
            $accounts.admin.ScopedCa | Should -BeExactly $false -Because 'a possible exclusion prevents the credit of the scoped policy too'
            (Get-RoleTokens $accounts.plain) | Should -Be @('EntraCARoles', 'EntraRiskCARoles')
            (Get-RoleTokens $accounts.admin) | Should -Be @('EntraCARoles', 'EntraRiskCARoles')
            (Get-RoleTokens $accounts.guest) | Should -Be @('EntraCARoles') -Because 'the risk policy excludes guests, which is a confirmed exclusion'
        }
        It 'leaves a confirmed exclusion confirmed' {
            $excluded = $script:excludeOpen.Accounts.excluded
            $excluded.Ca | Should -BeExactly ''
            $excluded.Risk | Should -BeExactly ''
            (Get-RoleTokens $excluded).Count | Should -Be 0
        }
        It 'counts the three open accounts in the run warning' {
            $script:excludeOpen.Text -match $script:runWarning | Should -BeTrue
            $Matches[1] | Should -BeExactly '3'
        }
    }

    Context 'a confirmed policy beside an uncertain one' {
        It 'keeps the confirmed name and adds the token' {
            $plain = $script:overlap.Accounts.plain
            $plain.Ca | Should -BeExactly 'Everyone'
            (Get-RoleTokens $plain) | Should -Be @('EntraCARoles')
            $script:overlap.Accounts.admin.Ca | Should -BeExactly 'Admins MFA; Everyone'
            (Get-RoleTokens $script:overlap.Accounts.admin).Count | Should -Be 0
        }
    }
}
