# PrivacyCloseOut.Tests.ps1 -- audit finding 03: an operator who passes -RestorePrivacySetting gets the tenant's report privacy setting
# (displayConcealedNames) restored AND read back, whichever way the run ends; without the switch nothing is written at close-out.
#
# These tests run the real orchestrator, the real Connection.psm1 and the real Helpers.psm1 in a child pwsh, from a copy of the repository in
# TestDrive. Every other module is a stand-in that returns the smallest result the orchestrator accepts, and the Microsoft Graph SDK is a stand-in
# module whose only endpoint is the report settings, backed by a JSON file that plays the tenant. No test reaches a service.

Describe 'Privacy close-out through the orchestrator' {
    BeforeAll {
        $script:repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:work = Join-Path $TestDrive 'closeout'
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

        # The stand-ins for the orchestrator's other modules. LOA_STUB_FAIL names the one step that throws.
        $appModules = @{
            CaConsultantDiagnostics = @'
if ($env:LOA_STUB_FAIL -eq 'diagnosticImport') {
    Add-Content "$env:LOA_STUB_LOG.diagnostic" 'IMPORT FAILURE'
    throw 'PRIVATE-IMPORT-CANARY'
}
function Get-LoaCaDiagnosticIssue {
    param($EntraData,[ref]$LinkIndex,$ScopeMap,$GuestUpns)
    if ($null -ne $EntraData) { Add-Content "$env:LOA_STUB_LOG.diagnostic" 'PROJECT' }
    if ($LinkIndex -and $ScopeMap.Evidence -and $null -ne $GuestUpns) {
        $LinkIndex.Value=@{Run='stub'}
        if ($env:LOA_STUB_FAIL -eq 'cleanup') {
            $LinkIndex.Value=[pscustomobject]@{Run='stub'}
            $LinkIndex.Value | Add-Member ScriptMethod Clear {
                Add-Content "$env:LOA_STUB_LOG.diagnostic" 'CLEAR-FAULT'
                throw 'PRIVATE-CLEANUP'
            }
        }
        Add-Content "$env:LOA_STUB_LOG.diagnostic" 'INDEX'
    }
    if ($env:LOA_STUB_FAIL -eq 'projection') { throw 'PRIVATE-PROJECTION' }
    if ($env:LOA_STUB_FAIL -in 'schedule','format','rendering','emptyDirectory','analysis','link') {
        @{State='Unverified'}
    }
}
function Format-LoaCaConsultantNotice {
    param($Issues)
    Add-Content "$env:LOA_STUB_LOG.diagnostic" 'FORMAT'
    if ($env:LOA_STUB_FAIL -in 'format','rendering') { throw 'PRIVATE-FORMAT' }
    if ($Issues.Count) { 'Anonymous diagnostic.' }
}
function Get-LoaCaDiagnosticReviewInput {
    param($Index,$Account,$Recommendations)
    if ($Index.Run -eq 'stub' -and $Account -and $Recommendations.Count -eq 1) {
        Add-Content "$env:LOA_STUB_LOG.diagnostic" 'INPUT'
    }
    throw 'PRIVATE-LINK'
}
'@
            ScenarioEngine          = @'
function Import-Scenarios { , @() }
function Invoke-Scenarios {
    if ($env:LOA_STUB_FAIL -in 'schedule','link') { return ,@(@{Tag='ENTRA_P2_DOWNGRADE'; Confidence='Review'; Savings=32.76}) }
    , @()
}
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
function Start-AuditLogQueries {
    param($SkippedWarnings)
    $SkippedWarnings.Add('temporary delay')
    @{ Submitted = $true; SubmitThrottled = $true }
}
function Get-LoaAuditCollectionOutcome {
    param($Handle,$Result,$Requested,$DrainWarned)
    if (!$Requested -or $DrainWarned -or !$Handle.Submitted) { throw 'Unexpected audit outcome inputs' }
    @{ State='Recovered'; RecoveredSubmission=$true; Planned=39; Drained=39; CompleteFamilies=3 }
}
function Complete-AuditLogQueries { Get-AuditLogDefaultResult }
'@
            SkuInventory            = @'
function Get-TenantSkuInventory {
    $upns = if ($env:LOA_STUB_FAIL -eq 'emptyDirectory') { @() } else { @('user@contoso.com') }
    @{
        AllUPNs = $upns; SubscribedSkus = @(); SignInDataLoaded = $false; LkpMailboxType = @{}; LkpUserObj = @{}; LkpSignIn = @{}
        UserLicenseMap = @{}; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}; LkpMailboxPrimarySmtp = @{}; GroupLicenseInventory = @()
    }
}
'@
            ExoCollection           = @'
function Get-ExoData { @{} }
function Get-UnifiedAuditLogIngestionState { }
'@
            EntraCollection         = @'
function Get-LoaCaScopeEvidence {
    param($EntraData,$AllUPNs,$GuestUpns)
    $evidence=@{}
    foreach ($account in $AllUPNs) { $evidence[$account]=@{Source='Mapped';Markers=@()} }
    @{Evidence=$evidence;General=@{};Risk=@{};ScopedGeneral=@{};ScopedRisk=@{};UnknownGeneral=@{};UnknownRisk=@{}}
}
function Get-EntraData {
    param($SkippedWarnings)
    if ($env:LOA_STUB_FAIL -in 'caClean','caRecovered','caPartial','caUser') {
        $key=[guid]::NewGuid().ToString()
        $policy=@{PolicyKey=[guid]::NewGuid().ToString()}
        $data=@{CaPolicyListComplete=$env:LOA_STUB_FAIL -ne 'caPartial';CaPoliciesIncludeAll=@($policy)}
        if ($env:LOA_STUB_FAIL -eq 'caRecovered') {
            $policy.ExcludeGroups=@($key)
            $data.GroupReadEvidence=@{$key=@{Complete=$true;Diagnostic=@{Recovery='Recovered'}}}
        }
        if ($env:LOA_STUB_FAIL -eq 'caUser') { $policy.ExcludeUsers=@($key) }
        return $data
    }
    if ($env:LOA_STUB_FAIL -in 'schedule','emptyDirectory','analysis','format','projection') {
        $SkippedWarnings.Add('Independent collection warning')
        return @{MembershipGaps=@{PimSchedule=$true; Pim=0; Groups=0}}
    }
    @{}
}
'@
            ComplianceCollection    = 'function Get-CompliancePosture { @{ Loaded = $false } }'
            UserContext             = @'
using module .\Classes.psm1
function Build-UserContext {
    if ($env:LOA_STUB_FAIL -eq 'analysis') { throw 'stub: user analysis failed' }
    $context = [UserContext]::new()
    $context.UPN = 'user@contoso.com'
    $context
}
'@
            OutputWriter            = @'
function Build-UserRow {
    if ($env:LOA_STUB_FAIL -eq 'link') { Add-Content "$env:LOA_STUB_LOG.diagnostic" 'ROW' }
    [pscustomobject]@{ 'User Principal Name' = 'user@contoso.com'; 'Assessment Category' = 'No Findings'; 'Assigned Licenses' = '[UNLICENSED]'; 'Estimated Annual Savings (EUR)' = 0 }
}
function Export-LicenseOptimizationCsv {
    param($Rows, [string]$OutputFolder, [string]$Timestamp)
    if ($env:LOA_STUB_FAIL -eq 'rendering') { throw 'stub: report rendering failed' }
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
function Export-OptimizationSummaryText {
    param($UserRows,$OutputFolder,$SkippedWarnings,$AuditLogOutcome)
    if ($env:LOA_STUB_FAIL -notin 'schedule','recovery') { return }
    if ($AuditLogOutcome) { Add-Content -LiteralPath $env:LOA_STUB_LOG -Value "Outcome $($AuditLogOutcome.State)" }
    $SkippedWarnings | Set-Content -LiteralPath "$env:LOA_STUB_LOG.warnings"
    Import-Module "$PSScriptRoot/RealSummary.psm1" -Scope Local -DisableNameChecking
    RealSummary\Export-OptimizationSummaryText -UserRows $UserRows -SummaryRows @([pscustomobject]@{Tier=2}) -OutputFolder $OutputFolder -SkippedWarnings $SkippedWarnings -AuditLogOutcome $AuditLogOutcome
}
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
        foreach ($name in $appModules.Keys) { $appModules[$name] | Set-Content -LiteralPath (Join-Path $script:app "modules\$name.psm1") }
        # Schedule and audit recovery cases exercise the production narrative writer inside the isolated child.
        Copy-Item "$script:repo/modules/SummaryEngine.psm1" "$script:app/modules/RealSummary.psm1"
        Copy-Item "$script:repo/modules/TagDisplay.psm1" "$script:app/modules/TagDisplay.psm1"
        # The Standard profile's one stand-in deliverable: the Word assessment, which fails on request.
        'param($OutputFolder, $CustomerName, $SummaryFile) if ($env:LOA_STUB_FAIL -eq ''deliverable'') { throw ''stub: Word assessment failed'' }' |
            Set-Content -LiteralPath (Join-Path $script:app 'postprocess\M365-AssessmentDoc.ps1')

        # The tenant. Modes other than 'ok' change only what happens to the close-out's own requests (the PATCH to true and the reads after it).
        $authentication = @'
function Connect-MgGraph { param($ClientId, $TenantId, $CertificateThumbprint, [switch]$NoWelcome) Add-Content -LiteralPath $env:LOA_STUB_LOG -Value 'CONNECT' }
function Get-MgContext {
    if ($env:LOA_STUB_FAIL -eq 'recovery') { return [pscustomobject]@{AuthType='AppOnly';Scopes=@('Member.Read.Hidden')} }
    [pscustomobject]@{ TenantId = 'synthetic' }
}
function Disconnect-MgGraph { [CmdletBinding()] param() Add-Content -LiteralPath $env:LOA_STUB_LOG -Value 'DISCONNECT' }
function Invoke-MgGraphRequest {
    [CmdletBinding()] param([string]$Method, [string]$Uri, [string]$Body, [string]$ContentType)
    if ($Uri -ne 'https://graph.microsoft.com/v1.0/admin/reportSettings') { throw "unexpected Graph request: $Method $Uri" }
    $tenant = Get-Content -LiteralPath $env:LOA_STUB_STATE -Raw | ConvertFrom-Json -AsHashtable
    $save = { $tenant | ConvertTo-Json | Set-Content -LiteralPath $env:LOA_STUB_STATE }
    if ($Method -eq 'PATCH') {
        $wanted = [bool]($Body | ConvertFrom-Json).displayConcealedNames
        Add-Content -LiteralPath $env:LOA_STUB_LOG -Value "PATCH $wanted"
        if (-not $wanted) {
            $tenant.concealed = $false
            $tenant.servesOldTrue = $tenant.mode -in 'oldRead', 'answerLost'
            & $save
            if ($tenant.mode -eq 'answerLost') { throw 'stub: the answer to the change was lost' }
            return
        }
        $tenant.servesOldTrue = $false
        if ($tenant.mode -eq 'patchFails') { throw 'stub: 403 on the report settings' }
        $tenant.closing = $true
        if ($tenant.mode -ne 'stale') { $tenant.concealed = $true }
        if ($tenant.mode -eq 'lag') { $tenant.oldReads = 2 }
        & $save
        return
    }
    if ($tenant.closing -and $tenant.mode -eq 'readFails') {
        Add-Content -LiteralPath $env:LOA_STUB_LOG -Value 'GET failed'
        throw 'stub: the report settings could not be read'
    }
    $value = [bool]$tenant.concealed
    if ($tenant.closing -and $tenant.oldReads -gt 0) { $tenant.oldReads--; & $save; $value = $false }
    if ($tenant.servesOldTrue) { $value = $true }
    Add-Content -LiteralPath $env:LOA_STUB_LOG -Value "GET $value"
    return @{ displayConcealedNames = $value }
}
'@
        $stubModules = @{
            'Microsoft.Graph.Authentication'             = $authentication
            'Microsoft.Graph.Users'                      = ''
            'Microsoft.Graph.Reports'                    = ''
            'Microsoft.Graph.Identity.DirectoryManagement' = 'function Get-MgOrganization { [pscustomobject]@{ DisplayName = ''Contoso''; VerifiedDomains = @() } }'
            'ImportExcel'                                = @'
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

        # The runner puts the stand-ins in front of anything installed, refuses to go on if the Graph stand-in is not the one in use, replaces
        # Start-Sleep so that a retry schedule costs no time, and turns a thrown run into one line and exit code 1.
        @'
param([string]$App, [string]$Stubs, [string]$Run, [string]$Switches, [string]$OutputProfile)
$PSStyle.OutputRendering = 'PlainText'
$env:PSModulePath = $Stubs + [IO.Path]::PathSeparator + $env:PSModulePath
foreach ($name in 'Microsoft.Graph.Authentication', 'Microsoft.Graph.Users', 'Microsoft.Graph.Reports', 'Microsoft.Graph.Identity.DirectoryManagement', 'ImportExcel') {
    Import-Module (Join-Path $Stubs "$name\$name.psm1") -Global -Force
}
$graph = (Get-Command Invoke-MgGraphRequest).Module
if ($null -eq $graph -or -not $graph.ModuleBase.StartsWith($Stubs, [StringComparison]::OrdinalIgnoreCase)) { throw 'The Graph stand-in is not the module in use.' }
function global:Disconnect-ExchangeOnline { [CmdletBinding(SupportsShouldProcess)] param() }
function global:Start-Sleep { param([double]$Seconds, [int]$Milliseconds) Add-Content -LiteralPath $env:LOA_STUB_LOG -Value "SLEEP $Seconds" }
$arguments = @{ OutputFolder = (Join-Path $Run 'output'); SkipEXO = $true; SkipAuditLog = ($env:LOA_STUB_FAIL -ne 'recovery'); SkipPbiActivity = $true; NoHeatmap = $true; OutputProfile = $OutputProfile }
foreach ($switch in @($Switches -split ',' | Where-Object { $_ })) { $arguments[$switch] = $true }
try {
    & (Join-Path $App 'Invoke-M365LOA.ps1') @arguments
} catch {
    Write-Host "THREW: $($_.Exception.Message)"
    exit 1
}
exit 0
'@ | Set-Content -LiteralPath $script:runner

        $script:runNumber = 0
        function script:Set-Tenant {
            param([Parameter(Mandatory)][string]$Path, [bool]$Concealed, [string]$Mode = 'ok')
            @{ concealed = $Concealed; mode = $Mode; closing = $false; oldReads = 0; servesOldTrue = $false } | ConvertTo-Json | Set-Content -LiteralPath $Path
        }

        # One run of the orchestrator. -TenantFile carries the tenant from one run to the next; without it each run gets its own.
        function script:Invoke-CloseOutRun {
            param(
                [string]$Switches = '', [string]$OutputProfile = 'Standard', [bool]$Concealed = $false, [string]$Mode = 'ok',
                [string]$Fail = '', [string]$TenantFile = ''
            )
            $script:runNumber++
            $run = Join-Path $script:work "run$($script:runNumber)"
            [void](New-Item -ItemType Directory -Path $run -Force)
            if (-not $TenantFile) { $TenantFile = Join-Path $run 'tenant.json'; Set-Tenant -Path $TenantFile -Concealed $Concealed -Mode $Mode }
            $log = Join-Path $run 'graph.log'
            [void](New-Item -ItemType File -Path $log -Force)

            $start = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh'))
            foreach ($argument in '-NoProfile', '-NonInteractive', '-File', $script:runner, '-App', $script:app, '-Stubs', $script:stubs, '-Run', $run, '-Switches', $Switches, '-OutputProfile', $OutputProfile) {
                $start.ArgumentList.Add($argument)
            }
            $start.WorkingDirectory = $script:app
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.UseShellExecute = $false
            $start.Environment['LOA_STUB_STATE'] = $TenantFile
            $start.Environment['LOA_STUB_LOG'] = $log
            $start.Environment['LOA_STUB_FAIL'] = $Fail
            [void]$start.Environment.Remove('LOA_OUTPUT_PROFILE')
            [void]$start.Environment.Remove('LOA_RUNTIME_HOST')
            [void]$start.Environment.Remove('LOA_DISTRIBUTION_ROOT')
            $process = [System.Diagnostics.Process]::Start($start)
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(120000)) { $process.Kill($true); throw 'The orchestrator run did not end within 120 seconds.' }
            $process.WaitForExit()
            $lines = @(Get-Content -LiteralPath $log)
            [pscustomobject]@{
                Folder    = $run
                ExitCode  = $process.ExitCode
                Output    = $stdout.Result + "`n" + $stderr.Result
                Text      = (($stdout.Result + ' ' + $stderr.Result) -replace '\s+', ' ')
                Threw     = [string](@($stdout.Result -split "`r?`n" | Where-Object { $_ -like 'THREW: *' }) -join ' ')
                Log       = $lines
                Calls     = [string[]]@($lines | Where-Object { $_ -match '^(GET|PATCH) ' })
                Concealed = [bool](Get-Content -LiteralPath $TenantFile -Raw | ConvertFrom-Json).concealed
            }
        }

        function script:Assert-CallsWhileConnected {
            # Every report-settings request sits between the connect and the disconnect; a run that aborted has no disconnect line.
            param($Run)
            $Run.Log[0] | Should -BeExactly 'CONNECT' -Because "the run reached the Graph stand-in; output: $($Run.Output)"
            $disconnect = [array]::IndexOf([string[]]$Run.Log, 'DISCONNECT')
            if ($disconnect -ge 0) {
                @($Run.Log | Select-Object -Skip ($disconnect + 1) | Where-Object { $_ -match '^(GET|PATCH) ' }).Count | Should -Be 0 -Because 'no request follows the disconnect'
            }
        }

        $script:banner = 'M365 License Optimization Assessment complete'
        $script:unverified = 'Privacy close-out unverified'
    }

    It 'keeps the verified privacy close-out when the optional disk module is absent' {
        $moduleFile=Join-Path $script:app 'modules/CaConsultantDiagnostics.psm1'
        $temporary="$moduleFile.disabled"
        Move-Item -LiteralPath $moduleFile -Destination $temporary
        try {
            $run=Invoke-CloseOutRun -Concealed $true -Switches RestorePrivacySetting
            $run.ExitCode | Should -Be 0
            $run.Text | Should -Match $script:banner
            $run.Text | Should -Not -Match 'CaConsultantDiagnostics'
            $run.Concealed | Should -BeTrue
            $run.Log | Should -Contain 'DISCONNECT'
            Assert-CallsWhileConnected $run
        } finally { Move-Item -LiteralPath $temporary -Destination $moduleFile }
    }

    It 'keeps normal reporting and verified privacy close-out on an optional diagnostic import failure' {
        $run = Invoke-CloseOutRun -Fail diagnosticImport -Concealed $true -Switches RestorePrivacySetting
        Get-Content "$($run.Folder)/graph.log.diagnostic" | Should -BeExactly 'IMPORT FAILURE'
        $run.ExitCode | Should -Be 0
        $run.Text | Should -Match $script:banner
        $run.Text | Should -Not -Match 'PRIVATE-IMPORT-CANARY'
        $run.Calls -join ';' | Should -BeExactly 'GET True;PATCH False;PATCH True;GET True'
        $run.Concealed | Should -BeTrue
        $run.Log | Should -Contain 'DISCONNECT'
        Assert-CallsWhileConnected $run
    }

    It 'uses the real formatter in Standard for <_> without writing a diagnostic to the run folder' -ForEach @(
        'caClean','caRecovered','caPartial','caUser'
    ) {
        $case=$_
        $moduleFile=Join-Path $script:app 'modules/CaConsultantDiagnostics.psm1'
        $stub=Get-Content $moduleFile -Raw
        try {
            Copy-Item "$script:repo/modules/CaConsultantDiagnostics.psm1" $moduleFile -Force
            $run=Invoke-CloseOutRun -Fail $case
            $run.ExitCode | Should -Be 0
            $sentence='The list of Conditional Access policies was incomplete.'
            $expected=if ($case -eq 'caPartial') { 1 } else { 0 }
            [regex]::Matches($run.Text,[regex]::Escape($sentence)).Count | Should -Be $expected
            $run.Text | Should -Not -Match 'enabled Conditional Access|read-only reference|assignment check|user exclusion'
            $files=@(Get-ChildItem $run.Folder -File -Recurse)
            $files.Count | Should -BeGreaterThan 0
            @($files | Select-String -SimpleMatch $sentence).Count | Should -Be 0
        } finally { Set-Content $moduleFile -NoNewline -Value $stub }
    }

    It 'never turns a failed privacy close-out into success when the formatter also throws' {
        $run=Invoke-CloseOutRun -Fail format -Switches RestorePrivacySetting -Mode patchFails
        $run.ExitCode | Should -Be 1
        $run.Threw | Should -Match $script:unverified
        $run.Text | Should -Not -Match 'PRIVATE-FORMAT'
        $run.Text | Should -Not -Match $script:banner
        $run.Log | Should -Contain 'DISCONNECT'
        (Get-Content "$($run.Folder)/graph.log.diagnostic") -join ' ' | Should -BeExactly 'PROJECT FORMAT'
    }

    It 'keeps the original outcome and cleanup when <Fail> fails' -ForEach @(
        @{Fail='format';Trace='PROJECT FORMAT'}
        @{Fail='projection';Trace='PROJECT'}
        @{Fail='rendering';Trace='PROJECT FORMAT'}
    ) {
        $run=Invoke-CloseOutRun -Fail $Fail -Concealed $true -Switches RestorePrivacySetting
        (Get-Content "$($run.Folder)/graph.log.diagnostic") -join ' ' | Should -BeExactly $Trace
        $run.Text | Should -Not -Match 'PRIVATE-|Anonymous diagnostic'
        if ($Fail -eq 'rendering') {
            $run.ExitCode | Should -Be 1
            $run.Threw | Should -Match 'stub: report rendering failed'
            $run.Text | Should -Not -Match $script:banner
        } else {
            $run.ExitCode | Should -Be 0
            [regex]::Matches($run.Text,'PIM role schedules or principal types').Count | Should -Be 1
            $run.Log | Should -Contain 'DISCONNECT'
        }
        $run.Calls -join ';' | Should -BeExactly 'GET True;PATCH False;PATCH True;GET True'
        $run.Concealed | Should -BeTrue
        Assert-CallsWhileConnected $run
    }

    It 'isolates the synthetic post-row seam and clears its index in <Profile> on <Fail>' -ForEach @(
        @{Profile='Standard';Fail='link';Trace='PROJECT INDEX ROW INPUT FORMAT CLEAR';Code=0}
        @{Profile='Standard';Fail='analysis';Trace='PROJECT INDEX CLEAR';Code=1}
        @{Profile='Standard';Fail='cleanup';Trace='PROJECT INDEX CLEAR-FAULT CLEAR';Code=0}
        @{Profile='Secure';Fail='link';Trace='ROW CLEAR';Code=0}
    ) {
        # Only the disposable script is enabled. No operator setting can turn it on.
        $entry=Join-Path $script:app 'Invoke-M365LOA.ps1'
        $original=Get-Content $entry -Raw
        $source=$original.Replace('$caLinkEnabled = $false','$caLinkEnabled = $true')
        ($source -cne $original) | Should -BeTrue
        $anchor='# PRIVACY CLOSE-OUT (opt-in)'
        $probe='if ($null -eq $caLinkIndex) { Add-Content "$env:LOA_STUB_LOG.diagnostic" "CLEAR" }'
        try {
            Set-Content $entry -Value $source.Replace($anchor,$probe+[Environment]::NewLine+$anchor)
            $run=Invoke-CloseOutRun -Fail $Fail -OutputProfile $Profile -Concealed $true -Switches RestorePrivacySetting
            $run.ExitCode | Should -Be $Code
            (Get-Content "$($run.Folder)/graph.log.diagnostic") -join ' ' | Should -BeExactly $Trace
            $run.Text | Should -Not -Match 'PRIVATE-'
            $run.Concealed | Should -BeTrue
            if ($Code -eq 0) {
                $run.Text | Should -Match $script:banner
                $run.Text | Should -Not -Match 'failed analysis and were skipped'
            } else {
                $run.Threw | Should -Match 'failed per-user analysis'
                $run.Text | Should -Not -Match 'Anonymous diagnostic'
            }
            if ($Profile -eq 'Secure') { $run.Text | Should -Not -Match 'Anonymous diagnostic' }
        } finally { Set-Content $entry -Value $original -NoNewline }
    }

    It 'reports the schedule gap once before the original <Fail> abort' -ForEach @(
        @{ Fail='emptyDirectory'; Reason='no users found in tenant inventory' }
        @{ Fail='analysis'; Reason='failed per-user analysis' }
    ) {
        $run = Invoke-CloseOutRun -Fail $Fail
        $run.ExitCode | Should -Be 1
        $run.Threw | Should -Match $Reason
        $run.Text | Should -Not -Match 'Anonymous diagnostic|PRIVATE-'
        $notice = 'PIM role schedules or principal types could not be verified completely'
        [regex]::Matches($run.Text,$notice).Count | Should -Be 1
        $run.Text.IndexOf($notice) | Should -BeLessThan $run.Text.IndexOf('THREW: ABORT:')
        if ($Fail -eq 'emptyDirectory') {
            $run.Text | Should -Not -Match 'assessments requiring review:'
        } else {
            $run.Text | Should -Match 'assessments requiring review: 0\.'
        }
    }

    It 'audit narrative exercises requested recovery in <_> without changing privacy behavior' -ForEach 'Standard','Secure' {
        $profileName = $_
        $run = Invoke-CloseOutRun -Fail recovery -Concealed $true -OutputProfile $profileName
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Calls | Should -Be @('GET True','PATCH False')
        $run.Concealed | Should -BeFalse
        Assert-CallsWhileConnected $run
        $run.Log | Should -Contain 'Outcome Recovered'
        $files = @(Get-ChildItem $run.Folder -Recurse -Filter 'M365_OptimizationSummary_*.txt')
        if ($profileName -eq 'Secure') { $files.Count | Should -Be 0 }
        else {
            $files.Count | Should -Be 1
            $text = Get-Content $files[0].FullName -Raw
            $text | Should -Match 'All 39 audit-log searches completed across three activity families after an initial submission delay'
            $text | Should -Not -Match 'DATA COLLECTION WARNINGS|temporary delay'
        }
    }

    It 'passes a schedule-only PIM gap through the <_> summary' -ForEach 'Standard','Secure' {
        $testProfile = $_
        $run = Invoke-CloseOutRun -Fail schedule -OutputProfile $testProfile
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $notice = 'PIM role schedules or principal types could not be verified completely\. Priced Entra ID P2 downgrade assessments requiring review: 1\.'
        [regex]::Matches($run.Text,$notice).Count | Should -Be 1
        $warnings = Get-Content "$($run.Folder)/graph.log.warnings" -Raw
        $warnings | Should -Not -Match 'Anonymous diagnostic'
        if ($testProfile -eq 'Secure') {
            $run.Text | Should -Not -Match 'Anonymous diagnostic'
            Test-Path "$($run.Folder)/graph.log.diagnostic" | Should -BeFalse
        } else {
            $run.Text | Should -Match ($notice+' Anonymous diagnostic\.')
            [regex]::Matches($run.Text,'Anonymous diagnostic').Count | Should -Be 1
            (Get-Content "$($run.Folder)/graph.log.diagnostic") -join ' ' | Should -BeExactly 'PROJECT FORMAT'
        }
        [regex]::Matches($warnings,$notice).Count | Should -Be 1
        $warnings | Should -Not -Match 'Directory-role PIM membership was incomplete'
        $warnings | Should -Match 'Independent collection warning'
        $files = @(Get-ChildItem $run.Folder -Recurse -Filter 'M365_OptimizationSummary_*.txt')
        if ($testProfile -eq 'Secure') { $files.Count | Should -Be 0 }
        else {
            $files.Count | Should -Be 1
            $text = Get-Content $files[0].FullName -Raw
            [regex]::Matches($text,$notice).Count | Should -Be 1
            [regex]::Matches($text,'Independent collection warning').Count | Should -Be 1
        }
    }

    Context 'the four switch combinations, on a tenant that starts concealed (<OutputProfile>)' -ForEach @(
        @{ OutputProfile = 'Standard' }
        @{ OutputProfile = 'Secure' }
    ) {
        It 'without a switch: the names are made visible and left visible, with the reminder' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Concealed $true

            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Text | Should -Match $script:banner
            $run.Calls -join ';' | Should -BeExactly 'GET True;PATCH False'
            $run.Concealed | Should -BeFalse
            $run.Text | Should -Match 'remains LOWERED'
            $run.Text | Should -Not -Match $script:unverified
            Assert-CallsWhileConnected $run
        }

        It 'with -RestorePrivacySetting: restored, read back and reported as verified' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Concealed $true -Switches 'RestorePrivacySetting'
            $trace="$($run.Folder)/graph.log.diagnostic"
            if ($OutputProfile -eq 'Standard') { @(Get-Content $trace) | Should -Be @('PROJECT') }
            else { Test-Path $trace | Should -BeFalse }

            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Text | Should -Match $script:banner
            $run.Calls -join ';' | Should -BeExactly 'GET True;PATCH False;PATCH True;GET True' -Because 'a run that asked to unhide sends the change back without a first read'
            $run.Concealed | Should -BeTrue
            $run.Text | Should -Match 'Report privacy setting verified'
            $run.Text | Should -Not -Match 'remains LOWERED'
            $run.Log | Should -Contain 'DISCONNECT'
            Assert-CallsWhileConnected $run
        }

        It 'with -KeepHashedUPNs: the setting is neither read nor written' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Concealed $true -Switches 'KeepHashedUPNs'

            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Text | Should -Match $script:banner
            $run.Calls.Count | Should -Be 0
            $run.Concealed | Should -BeTrue
            $run.Text | Should -Not -Match 'remains LOWERED'
            $run.Text | Should -Not -Match 'Report privacy setting'
            Assert-CallsWhileConnected $run
        }

        It 'with both switches: nothing is changed, and one read verifies that the names are concealed' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Concealed $true -Switches 'KeepHashedUPNs,RestorePrivacySetting'

            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Text | Should -Match $script:banner
            $run.Calls -join ';' | Should -BeExactly 'GET True'
            $run.Concealed | Should -BeTrue
            $run.Text | Should -Match 'Report privacy setting verified'
            Assert-CallsWhileConnected $run
        }
    }

    Context 'an engagement of two runs' {
        It 'ends with the names concealed although the closing run found them already visible' {
            $tenant = Join-Path $script:work 'engagement.json'
            Set-Tenant -Path $tenant -Concealed $true

            $first = Invoke-CloseOutRun -TenantFile $tenant
            $first.ExitCode | Should -Be 0 -Because $first.Output
            $first.Concealed | Should -BeFalse -Because 'the first run leaves the names visible on purpose'

            $second = Invoke-CloseOutRun -TenantFile $tenant -Switches 'RestorePrivacySetting'
            $second.ExitCode | Should -Be 0 -Because $second.Output
            $second.Concealed | Should -BeTrue
            $second.Calls -join ';' | Should -BeExactly 'GET False;GET False;PATCH True;GET True' -Because 'one close-out: read, restore, read back'
            $second.Log | Should -Contain 'DISCONNECT'
            Assert-CallsWhileConnected $second
        }
    }

    Context 'a run that made the names visible while Graph still serves the old value' {
        It 'sends the change back and does not take the old read as proof (<Case>)' -ForEach @(
            @{ Case = 'the audit aborts at once'; Mode = 'oldRead'; Fail = 'emptyDirectory'; Exit = 1 }
            @{ Case = 'the audit completes'; Mode = 'oldRead'; Fail = ''; Exit = 0 }
            @{ Case = 'the answer to the unhide change was lost'; Mode = 'answerLost'; Fail = ''; Exit = 0 }
        ) {
            $run = Invoke-CloseOutRun -Concealed $true -Switches 'RestorePrivacySetting' -Mode $Mode -Fail $Fail

            $run.ExitCode | Should -Be $Exit -Because $run.Output
            $run.Calls -join ';' | Should -BeExactly 'GET True;PATCH False;PATCH True;GET True'
            $run.Concealed | Should -BeTrue
            Assert-CallsWhileConnected $run
        }
    }

    Context 'an audit that aborts (<Case>)' -ForEach @(
        @{ Case = 'empty directory'; Fail = 'emptyDirectory'; Original = 'no users found in tenant inventory' }
        @{ Case = 'every user fails analysis'; Fail = 'analysis'; Original = 'failed per-user analysis' }
        @{ Case = 'unexpected exception in collection'; Fail = 'collection'; Original = 'stub: usage report collection failed' }
        @{ Case = 'rendering failure'; Fail = 'rendering'; Original = 'stub: report rendering failed' }
    ) {
        It 'still closes out once when asked, and ends with its own error' {
            $run = Invoke-CloseOutRun -Switches 'RestorePrivacySetting' -Fail $Fail

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Threw | Should -Match ([regex]::Escape($Original))
            $run.Calls -join ';' | Should -BeExactly 'GET False;GET False;PATCH True;GET True'
            $run.Concealed | Should -BeTrue
            $run.Text | Should -Not -Match $script:banner
            Assert-CallsWhileConnected $run
        }

        It 'writes nothing at close-out without the switch' {
            $run = Invoke-CloseOutRun -Fail $Fail

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Threw | Should -Match ([regex]::Escape($Original))
            $run.Calls -join ';' | Should -BeExactly 'GET False'
            $run.Concealed | Should -BeFalse
            $run.Text | Should -Not -Match $script:unverified
        }

        It 'reports a close-out that failed as well, and keeps its own error as the one thrown' {
            $run = Invoke-CloseOutRun -Switches 'RestorePrivacySetting' -Fail $Fail -Mode 'patchFails'

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Threw | Should -Match ([regex]::Escape($Original))
            $run.Text | Should -Match $script:unverified
            $run.Text | Should -Match 'Settings > Org settings > Reports'
        }
    }

    Context 'a close-out that cannot be verified (<OutputProfile>)' -ForEach @(
        @{ OutputProfile = 'Standard' }
        @{ OutputProfile = 'Secure' }
    ) {
        It 'fails the run with no success banner when the restore request fails' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Switches 'RestorePrivacySetting' -Mode 'patchFails'

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Text | Should -Not -Match $script:banner
            $run.Threw | Should -Match $script:unverified
            $run.Threw | Should -Match 'Settings > Org settings > Reports'
            $run.Calls -join ';' | Should -BeExactly 'GET False;GET False;PATCH True' -Because 'a refused change is not read back as if it had been made'
            $run.Log | Should -Contain 'DISCONNECT'
        }

        It 'fails the run when the change is accepted but every read back still shows visible names' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Switches 'RestorePrivacySetting' -Mode 'stale'

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Text | Should -Not -Match $script:banner
            $run.Threw | Should -Match $script:unverified
            $run.Calls -join ';' | Should -BeExactly 'GET False;GET False;PATCH True;GET False;GET False;GET False;GET False;GET False'
            @($run.Log | Where-Object { $_ -like 'SLEEP *' }) -join ';' | Should -BeExactly 'SLEEP 5;SLEEP 10;SLEEP 15;SLEEP 30'
            $run.Concealed | Should -BeFalse
        }

        It 'fails the run when the setting cannot be read back' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Switches 'RestorePrivacySetting' -Mode 'readFails'

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Text | Should -Not -Match $script:banner
            $run.Threw | Should -Match $script:unverified
            @($run.Log | Where-Object { $_ -eq 'GET failed' }).Count | Should -Be 5
        }

        It 'reports both a failed deliverable and the unverified close-out' {
            $run = Invoke-CloseOutRun -OutputProfile $OutputProfile -Switches 'RestorePrivacySetting' -Mode 'stale' -Fail 'deliverable'

            $run.ExitCode | Should -Be 1 -Because $run.Output
            $run.Text | Should -Not -Match $script:banner
            $run.Threw | Should -Match 'stub: (Word assessment|customer workbook) failed'
            $run.Text | Should -Match $script:unverified
        }
    }

    It 'reports failed reconciliation after restoring privacy and disconnecting' {
        $run = Invoke-CloseOutRun -Switches 'RestorePrivacySetting' -Concealed $true -Fail 'validation'
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Text | Should -Not -Match $script:banner
        $run.Threw | Should -Match 'stub: unreconciled amounts'
        $run.Log | Should -Contain 'DISCONNECT'
        $run.Concealed | Should -BeTrue
    }

    Context 'a delayed read back' {
        It 'succeeds once the new value is served, and waits only as long as that took' {
            $run = Invoke-CloseOutRun -Switches 'RestorePrivacySetting' -Mode 'lag'

            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Text | Should -Match $script:banner
            $run.Calls -join ';' | Should -BeExactly 'GET False;GET False;PATCH True;GET False;GET False;GET True'
            @($run.Log | Where-Object { $_ -like 'SLEEP *' }) -join ';' | Should -BeExactly 'SLEEP 5;SLEEP 10'
            $run.Concealed | Should -BeTrue
        }
    }
}
