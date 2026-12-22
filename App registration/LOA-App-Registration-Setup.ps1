# ========================================================
# App Registration Setup Script - FOR CUSTOMER USE
# All Required Permissions for M365 License Optimization Audit
# ========================================================

<#
.SYNOPSIS
    Customer-side script to create auditor access for M365 License Optimization Audit.

.DESCRIPTION
    This script should be run by the CUSTOMER (company being audited) to create
    secure, read-only access for an external auditor to conduct the M365 License
    Optimization Report.

    What this script does:
    - Creates an App Registration with read-only permissions
    - Generates a certificate for secure authentication
    - Configures access to Microsoft Graph and Exchange Online
    - Grants admin consent to the enterprise app automatically
    - Creates a complete package for the auditor

.NOTES
    WHO RUNS THIS: Customer's Global Administrator
    PERMISSIONS REQUIRED: Global Administrator role
    OUTPUT: Complete auditor package ready to send

.EXAMPLE
    .\LOA-App-Registration-Setup.ps1
#>

# ========================================================
# CONFIGURATION
# ========================================================

# Every step below is written for PowerShell's default 'Continue' error preference: a failed
# Graph or Exchange call reports a non-terminating error and the step records the outcome. A
# console session set to 'Stop' would turn each of those into an abort that skips the rest of
# the setup and leaves the setup log open, so the preference is pinned for this script. Run as a
# file, as documented, the pin stays in the script's own scope; pasted into a console or
# dot-sourced, it changes that console's preference, like every other variable the script sets.
$ErrorActionPreference = 'Continue'

$appDisplayName = "M365 License Optimization Audit"
$certificatePassword = Read-Host -Prompt "Enter password for certificate (will be generated)" -AsSecureString

# ========================================================
# SETUP LOG (local troubleshooting transcript)
# ========================================================
# Every run records its console output in a timestamped transcript, so a step that failed can
# be diagnosed after the run. The log goes into a Logs folder NEXT TO THIS SCRIPT and never into
# the auditor package folder (STEP 3): that folder is zipped and sent to the auditor, and the log
# records this tenant's own identifiers (tenant, application and service principal ids). The
# log stays on this machine. It starts AFTER the certificate password prompt above, so that
# prompt is not in it at all (Read-Host -AsSecureString does not echo the password anyway).
#
# The script body is deliberately NOT wrapped in try/finally to guarantee the stop: inside a
# try, PowerShell turns every statement-terminating error (a method call on $null, a .NET
# exception, a parameter-binding error) into one that aborts the whole script, where today the
# script reports it and carries on (verified on Windows PowerShell 5.1 and PowerShell 7).
# Instead Stop-SetupLog runs on every way out: the normal end, each explicit exit, and the catch
# of each top-level call that is meant to stop the script (the -ErrorAction Stop calls in
# STEP 1 and STEP 2). A Ctrl+C, or a failure the script does not expect to stop it, leaves the
# log open until the console is closed, and it then also records what follows in that console.

# Prints everything an error record carries -- message, type, target, the failing command and
# line, the inner exception and the script stack -- in dark grey, so the transcript holds it.
# Called from every catch that reports a failure. The catches that ARE the control flow do not
# call it (the -ServiceId/-ObjectId parameter fallback in STEP 9), and a loop reports its first
# or last failure once instead of one block per item (the STEP 7 readiness poll, STEP 8 consent).
function Write-ErrorDetail {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)
    if (-not $ErrorRecord) { return }
    Write-Host "    -- error detail (for troubleshooting) --" -ForegroundColor DarkGray
    Write-Host "    Message: $($ErrorRecord.Exception.Message)" -ForegroundColor DarkGray
    Write-Host "    Type:    $($ErrorRecord.Exception.GetType().FullName)" -ForegroundColor DarkGray
    Write-Host "    Target:  $($ErrorRecord.TargetObject)" -ForegroundColor DarkGray
    Write-Host "    Command: $($ErrorRecord.InvocationInfo.MyCommand)" -ForegroundColor DarkGray
    Write-Host "    Line:    $($ErrorRecord.InvocationInfo.ScriptLineNumber)" -ForegroundColor DarkGray
    if ($ErrorRecord.Exception.InnerException) {
        Write-Host "    Inner:   $($ErrorRecord.Exception.InnerException.Message)" -ForegroundColor DarkGray
    }
    if ($ErrorRecord.ScriptStackTrace) {
        foreach ($stackLine in ($ErrorRecord.ScriptStackTrace -split "`r?`n")) {
            Write-Host "    Stack:   $stackLine" -ForegroundColor DarkGray
        }
    }
}

# Stops the transcript THIS script started, once. It does nothing when the log never started,
# so it can never stop a transcript the operator had running before the script.
function Stop-SetupLog {
    if (-not $script:setupLogPath) { return }
    $stoppingLogPath = $script:setupLogPath
    $script:setupLogPath = $null
    Write-Host "`n  Setup log saved to: $stoppingLogPath" -ForegroundColor Gray
    Write-Host "  It stays on this machine and is not part of the auditor package." -ForegroundColor Gray
    try {
        Stop-Transcript -ErrorAction Stop | Out-Null
    } catch {
        Write-Host "  ! Could not close the setup log cleanly: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-ErrorDetail $_
    }
}

# $PSScriptRoot is empty when the script text is pasted into a console instead of run as a
# file; the current directory is the only folder there is then.
$setupScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$setupLogPath   = $null
try {
    $setupLogDir = Join-Path $setupScriptDir 'Logs'
    if (-not (Test-Path -LiteralPath $setupLogDir -PathType Container)) {
        New-Item -ItemType Directory -Path $setupLogDir -Force -ErrorAction Stop | Out-Null
    }
    $setupLogFile = Join-Path $setupLogDir "LOA-App-Registration-Setup-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
    Start-Transcript -LiteralPath $setupLogFile -ErrorAction Stop | Out-Null
    $setupLogPath = $setupLogFile
    Write-Host "  Setup log: $setupLogPath" -ForegroundColor Gray
} catch {
    Write-Host "  ! Could not start the setup log, continuing without one: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-ErrorDetail $_
}
Write-Host "  PowerShell $($PSVersionTable.PSVersion) on $([System.Environment]::OSVersion.VersionString), run by $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Gray

# ========================================================
# MICROSOFT GRAPH API PERMISSIONS (Application)
# ========================================================
# These are the minimum permissions required by
# M365-LOA.ps1
# All are read-only EXCEPT ReportSettings.ReadWrite.All (unhides UPNs by default; customer must re-enable privacy manually)

$graphPermissions = @(
    # Core Directory & User Permissions
    "User.Read.All",                              # User profiles, assigned licenses, account state
    "Member.Read.Hidden",                        # Read hidden group memberships
    "Group.Read.All",                             # Group memberships, license groups, MDO/CA scope resolution
    "Organization.Read.All",                      # Organization config, tenant info, subscriptions
    "ReportSettings.ReadWrite.All",               # Unhide UPNs in usage reports (displayConcealedNames)

    # Reporting (11 usage reports + activation detail)
    "Reports.Read.All",                           # All M365 usage reports (Email, Teams, OneDrive, SharePoint, Apps)

    # Sign-In Activity & Audit Logs (beta endpoint)
    "AuditLog.Read.All",                          # Sign-in activity (last interactive/non-interactive), license assignment states
    "Directory.Read.All",                         # Required alongside AuditLog.Read.All for auditLogs/signIns queries (Graph checks tenant licensing; intermittent 403 without it)

    # Identity & Access Management
    "Policy.Read.All",                            # Conditional Access policies (risk-based CA detection)
    "RoleManagement.Read.Directory",              # PIM eligible/active role assignments, admin role definitions
    "PrivilegedEligibilitySchedule.Read.AzureADGroup", # PIM for Groups eligible members and owners (does the account need Entra ID P2)
    "PrivilegedAssignmentSchedule.Read.AzureADGroup",  # PIM for Groups time-bound members and owners
    "RoleManagementPolicy.Read.AzureADGroup",     # PIM for Groups activation approvers
    "AccessReview.Read.All",                      # Access review reviewers and reviewed users
    "EntitlementManagement.Read.All",             # Access package assignees

    # Cloud Licensing (beta — subscription lifecycle, trial detection, capacity queue)
    "CloudLicensing.Read.All",                    # Allotments, trial state, assignment errors, waiting members

    # Device Management (Intune)
    "DeviceManagementManagedDevices.Read.All",    # Enrolled device count per user (Intune shelfware detection)
    "DeviceManagementApps.Read.All",              # Intune app protection and app configuration policies (does app protection without device enrollment depend on Intune)

    # Cloud PC (Windows 365) — beta endpoint for remote connection usage
    "CloudPC.Read.All",                           # Cloud PC usage hours, last active time, device type (dormant CPC detection)

    # PSTN Call Records (Teams calling-plan tier rightsizing + Direct Routing telephony evidence)
    "CallRecords.Read.All",                       # getPstnCalls + getDirectRoutingCalls call logs (calling-plan rightsize scenario 106; Direct Routing usage evidence for 090/180/250)
    "AuditLogsQuery.Read.All"                     # Purview audit log: Power Apps launches, flow and agent authoring, Copilot interactions (counts only)
)

# Single source of truth for the human-readable descriptions shown to the
# customer in App-Registration-Details.txt (STEP 11). Deep-review DR-022a:
# the details file used to carry its own hardcoded 11-line copy of this list,
# which silently fell out of sync with $graphPermissions above (missing
# CloudLicensing.Read.All and CloudPC.Read.All entirely). STEP 11 now
# generates the details-file list BY ITERATING $graphPermissions itself, so
# a permission added/removed there can never again drift from what the
# customer is told was granted. A permission present in $graphPermissions
# but missing from this map still renders (name-only, no description)
# instead of silently vanishing from the file.
$graphPermissionDescriptions = @{
    "User.Read.All"                           = "user profiles, assigned licenses, account state"
    "Member.Read.Hidden"                      = "hidden group memberships for group-based assignments and policy scope"
    "Group.Read.All"                          = "group memberships, license groups, MDO/CA scope resolution"
    "Organization.Read.All"                   = "organization config, tenant info, subscriptions"
    "ReportSettings.ReadWrite.All"             = "unhide anonymized UPNs in usage reports -- displayConcealedNames"
    "Reports.Read.All"                        = "all M365 usage reports (Email, Teams, OneDrive, SharePoint, Apps)"
    "AuditLog.Read.All"                       = "sign-in activity (last interactive/non-interactive), license assignment states"
    "Directory.Read.All"                      = "required alongside AuditLog.Read.All for sign-in log queries"
    "Policy.Read.All"                         = "Conditional Access policies -- risk-based CA detection"
    "RoleManagement.Read.Directory"           = "PIM eligible/active role assignments, admin role definitions"
    "PrivilegedEligibilitySchedule.Read.AzureADGroup" = "PIM for Groups eligible members and owners -- read to see whether an account depends on Entra ID P2 before a downgrade is assessed"
    "PrivilegedAssignmentSchedule.Read.AzureADGroup"  = "PIM for Groups time-bound members and owners -- same purpose"
    "RoleManagementPolicy.Read.AzureADGroup"  = "PIM for Groups activation settings -- read to find who approves activations"
    "AccessReview.Read.All"                   = "access reviews -- read to find reviewers and reviewed users"
    "EntitlementManagement.Read.All"          = "access package assignments -- read to find assignees"
    "CloudLicensing.Read.All"                 = "subscription lifecycle, trial state, assignment errors, waiting members"
    "DeviceManagementManagedDevices.Read.All" = "enrolled device count per user (Intune shelfware detection)"
    "DeviceManagementApps.Read.All"           = "Intune app protection and app configuration policies -- read to see whether app protection without device enrollment depends on Intune"
    "CloudPC.Read.All"                        = "Cloud PC usage hours, last active time, device type (dormant CPC detection)"
    "CallRecords.Read.All"                    = "PSTN + Direct Routing call logs for calling-plan rightsizing and telephony usage evidence"
    "AuditLogsQuery.Read.All"                 = "Purview audit log: Power Apps launches, flow and agent authoring, Copilot interactions -- reads audit records to count activity and does not retain, log or export file names, URLs, message content or any raw audit content"
}

# Finding 3 (cubic PR #108): per-permission GRANT OUTCOME map, keyed off $graphPermissions
# (the same single source of truth STEP 6/8 and STEP 11 iterate). STEP 8 admin consent can
# partially fail WITHOUT throwing (see its retry/still-failed handling), so building the
# STEP 11 details list straight from $graphPermissions would claim a failed permission was
# granted. THREE states (Finding 3, cubic PR #108 round 2): 'Granted' (STEP 8 recorded a
# success or the STEP 8b reconciliation confirmed it against the tenant), 'Failed' (default --
# not proven granted), 'Unverified' (STEP 8 threw / the operator used the manual portal
# fallback / the reconciliation query itself failed, so the grant could not be confirmed
# either way -> "NOT VERIFIED THIS RUN", never a false NOT GRANTED after a manual consent).
# $graphPermIdToName maps the AppRole GUIDs STEP 8 works with back to the permission name.
$graphPermGranted  = @{}
foreach ($p in $graphPermissions) { $graphPermGranted[$p] = 'Failed' }
$graphPermIdToName = @{}

# ========================================================
# EXCHANGE ONLINE / PURVIEW RBAC ROLES (Application, STEP 9)
# ========================================================
# Single source of truth for the Exchange/Purview management roles assigned to
# the app's service principal. Defined here -- exactly like $graphPermissions
# above -- so the STEP 9 grant loop AND the STEP 11 App-Registration-Details.txt
# permissions list both iterate the SAME array and can never drift (the DR-022a
# lesson that produced the generated Graph list, applied to the EXO roles).
#
# - View-Only Configuration     : MDO/ATP policy rules (Get-SafeLinksRule, etc.)
# - View-Only Recipients        : Get-EXOMailbox (mailbox type, litigation hold, archive)
#
# View-Only Retention Management is DELIBERATELY NOT in this array (PR-9, live-tenant
# disproof): that role exists ONLY in the Security & Compliance role store, not in
# Exchange Online's, so New-ManagementRoleAssignment -Role "View-Only Retention Management"
# -App ... inside the Connect-ExchangeOnline session fails on a real tenant with
# "The 'View-Only Retention Management' management role can't be found". The two roles
# above exist in BOTH stores, which is why the EXO grant loop works for them. Retention is
# granted by its own Security & Compliance step (STEP 9c) via a role group -- see the
# $retention* variables below.
$exoRoles = @(
    "View-Only Configuration"
    "View-Only Recipients"
)
$exoRoleDescriptions = @{
    "View-Only Configuration"         = "MDO policy rules"
    "View-Only Recipients"            = "mailbox properties, litigation hold"
}

# ========================================================
# MICROSOFT PURVIEW RETENTION ROLE (Security & Compliance, STEP 9c)
# ========================================================
# View-Only Retention Management is the least-privileged read-only role for retention
# config (verified against Microsoft Learn, "Get started with data lifecycle management"
# > Permissions: "For a read-only role, use View-Only Retention Management"; the read-write
# counterpart is Retention Management). It lives in the Security & Compliance role store, so
# STEP 9c grants it via a role group in a Connect-IPPSSession session (NOT the EXO one).
# Without it, ComplianceCollection's retention fetch fails and RetentionPoliciesLoaded stays
# false on every run, suppressing the Business Premium Purview reclaim finding (260) and
# mis-characterizing retention-only tenants (285).
$retentionRoleName        = "View-Only Retention Management"
$retentionRoleDescription = "Purview retention policy visibility"
$retentionRoleGroupName   = "M365-LOA Retention Readers"

# Finding 2/3 (cubic PR #108) three-state grant-outcome, applied to the retention role:
# 'Granted' (STEP 9c assigned it or found it already in place), 'Failed' (an S&C command
# actually failed), 'Unverified' (the STEP 9c step was skipped/declined, so the state was
# never observed -> "NOT VERIFIED THIS RUN", never a false NOT GRANTED on a re-run where a
# prior run already granted it). Default 'Unverified' so a skipped step leaves it unobserved.
$retentionRoleGranted = 'Unverified'

# Finding 3 (cubic PR #108) + Finding 2 (cubic PR #108 round 2): per-role GRANT OUTCOME map,
# keyed off $exoRoles, with THREE states -- 'Granted' (assigned this run or already present),
# 'Failed' (an assignment attempt was made and failed, or the Exchange step the operator asked
# for failed before reaching the role), and 'Unverified' (the Exchange step was skipped/declined,
# so the role's state was never observed this run). Default 'Unverified':
# a customer RE-RUNNING setup and DECLINING the Exchange step must NOT be told their long-
# granted roles are "NOT GRANTED -- grant manually" (false, and instructs needless work). An
# unobserved state renders "NOT VERIFIED THIS RUN" instead; NOT GRANTED is asserted ONLY for a
# state STEP 9 actually observed as failed. Initialized here (before STEP 9) so a skipped or
# declined Exchange step leaves every role at 'Unverified'; STEP 9's outer catch records a
# failed step as 'Failed' for every role it had not settled.
$exoRoleGranted = @{}
foreach ($r in $exoRoles) { $exoRoleGranted[$r] = 'Unverified' }

# The Exchange.ManageAsApp admin consent (STEP 9) -- without it the app cannot sign in to Exchange
# Online at all, whatever roles it holds. Same three states: 'Granted' (the consent was made or
# found), 'Failed' (a read that succeeded shows no consent after the attempt), 'Unverified' (the
# step was declined, the Exchange Online resource principal or its app role was not found, or the
# consent could not be read). Default 'Unverified', so a declined step is never shown as a failure.
$exchangeConsentGranted = 'Unverified'

# ========================================================
# FABRIC / POWER BI READ-ONLY ADMIN API GROUP (STEP 9d)
# ========================================================
# Power BI/Fabric admin REST APIs used for activity-log-based Power BI Pro
# right-sizing are NOT Microsoft Graph permissions (Learn-verified 2026-09-01).
# A service principal reaches them only by (a) membership of an Entra
# SECURITY group and (b) the Fabric tenant setting "Service principals can
# access read-only admin APIs" enabled and scoped to that group. That tenant
# setting is a Fabric-admin portal action and cannot be flipped by script, so
# STEP 9d only creates/reuses the group and adds the service principal as a
# member -- App-Registration-Details.txt documents the remaining manual step.
# The app must NOT carry admin-consent Power BI application permissions --
# that combination causes HTTP 401 for service-principal callers of these
# APIs, so $graphPermissions above stays untouched by this step.
$fabricGroupName = "M365-LOA Fabric Admin API"

# Same three-state grant-outcome vocabulary as $exoRoleGranted / $retentionRoleGranted:
# 'Granted' (the group exists and the service principal is an observed member), 'Failed'
# (an attempt threw or the observed membership check failed), 'Unverified' (STEP 9d was
# skipped/declined, so the group's state was never observed this run). Default 'Unverified'
# so a skipped step never renders a false NOT CREATED on a re-run.
$fabricGroupState = 'Unverified'

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "  M365 LICENSE OPTIMIZATION AUDIT - CUSTOMER SETUP SCRIPT" -ForegroundColor Cyan
Write-Host "  Creating Secure Auditor Access" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "`nWHO RUNS THIS SCRIPT?" -ForegroundColor Yellow
Write-Host "  You (the customer being audited)" -ForegroundColor White
Write-Host "  Requires: Global Administrator permissions`n" -ForegroundColor White

Write-Host "WHAT THIS SCRIPT DOES:" -ForegroundColor Yellow
Write-Host "  1. Creates an App Registration for auditor access" -ForegroundColor White
Write-Host "  2. Generates a secure certificate (3-month validity)" -ForegroundColor White
Write-Host "  3. Assigns READ-ONLY permissions for license analysis" -ForegroundColor White
Write-Host "  4. Grants admin consent automatically" -ForegroundColor White
Write-Host "  5. Configures Exchange Online read-only access (mailbox type, litigation hold)" -ForegroundColor White
Write-Host "  6. Creates a package to send to your auditor`n" -ForegroundColor White

Write-Host "AFTER THIS SCRIPT:" -ForegroundColor Yellow
Write-Host "  -> You send the generated package to your auditor" -ForegroundColor White
Write-Host "  -> Auditor uses it to run the LOA" -ForegroundColor White
Write-Host "  -> You can revoke access anytime in Azure Portal`n" -ForegroundColor White

Write-Host "App Name: $appDisplayName" -ForegroundColor White
Write-Host "`nPermissions Summary:" -ForegroundColor Yellow
Write-Host "  Microsoft Graph API: $($graphPermissions.Count) permissions (Application)" -ForegroundColor White
Write-Host "  Exchange Online: 1 permission + $($exoRoles.Count) role assignments" -ForegroundColor White
Write-Host "  Microsoft Purview: 1 Security & Compliance role group ($retentionRoleName)" -ForegroundColor White
Write-Host "`n  ALL PERMISSIONS ARE READ-ONLY except ReportSettings.ReadWrite.All" -ForegroundColor Green
Write-Host "  ReportSettings.ReadWrite.All is used ONLY to unhide anonymized user data" -ForegroundColor Green
Write-Host "  in usage reports (default behavior). Customer must re-enable privacy" -ForegroundColor Green
Write-Host "  manually after the audit in M365 Admin Center > Org settings > Reports.`n" -ForegroundColor Green

# True only for an answer that starts with Y. Every Y/N prompt below is read through this, so
# a prompt nobody answered means No. Read-Host returns $null when there is no console input to
# read (closed or redirected input); '$answer.Trim()' then failed, PowerShell skipped the whole
# 'if', and the run went on as if the answer to this first prompt had been Y, and with no app
# at all after "Use existing app?" (reproduced on Windows PowerShell 5.1 and PowerShell 7).
function Test-YesAnswer {
    param($Answer)
    return ([string]$Answer).Trim() -match '^[Yy]'
}

$confirm = Read-Host "Do you want to continue? (Y/N)"
if (-not (Test-YesAnswer $confirm)) {
    Write-Host "`nSetup cancelled by user." -ForegroundColor Yellow
    Stop-SetupLog
    exit
}

# ========================================================
# STEP 1: INSTALL REQUIRED MODULES
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 1: Checking Required PowerShell Modules" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# DLLPickle pre-loads the newest MSAL assemblies so that Graph SDK and
# ExchangeOnlineManagement share the same version — prevents both the
# "assembly already loaded" conflict AND the WAM broker NullReferenceException.
if (-not (Get-Module -ListAvailable -Name DLLPickle)) {
    Write-Host "  Installing DLLPickle (MSAL conflict resolver)..." -ForegroundColor Yellow
    Install-Module -Name DLLPickle -Force -AllowClobber -Scope CurrentUser
}
# A failure here ends the script by design; the catch only closes the setup log first and
# rethrows, so the script still stops exactly as before (see SETUP LOG). Same for the three
# other -ErrorAction Stop calls in STEP 1 and STEP 2.
try {
    Import-Module DLLPickle -Force -ErrorAction Stop
} catch {
    Write-ErrorDetail $_; Stop-SetupLog; throw
}
Import-DPLibrary
Write-Host "  + DLLPickle loaded (MSAL conflicts resolved)" -ForegroundColor Green

# Microsoft.Graph sub-modules must all be the same version.
# A mismatch (e.g. Authentication 2.25 vs Applications 2.34) causes
# assembly-load failures. Update all Graph modules together.
$graphModules = @('Microsoft.Graph.Authentication', 'Microsoft.Graph.Applications', 'Microsoft.Graph.Identity.DirectoryManagement', 'Microsoft.Graph.Groups')

foreach ($mod in $graphModules) {
    if (-not (Get-Module -ListAvailable -Name $mod)) {
        Write-Host "  Installing $mod..." -ForegroundColor Yellow
        Install-Module -Name $mod -Force -AllowClobber -Scope CurrentUser
    }
    try {
        Import-Module $mod -Force -ErrorAction Stop
    } catch {
        Write-ErrorDetail $_; Stop-SetupLog; throw
    }
    Write-Host "  + $mod $((Get-Module $mod).Version) loaded" -ForegroundColor Green
}

# ExchangeOnlineManagement 3.9.x has a regression where Connect-IPPSSession with
# cert auth throws NullReferenceException, which breaks the LOA's compliance posture
# collection. Pin to 3.7.2 (last known-good) to avoid this.
$exoTarget = '3.7.2'
$exoInstalled = Get-Module -ListAvailable -Name ExchangeOnlineManagement |
    Where-Object { $_.Version -eq [version]$exoTarget } | Select-Object -First 1
if (-not $exoInstalled) {
    Write-Host "  Installing ExchangeOnlineManagement $exoTarget (pinned -- 3.9.x has Connect-IPPSSession regression)..." -ForegroundColor Yellow
    Install-Module -Name ExchangeOnlineManagement -RequiredVersion $exoTarget -Force -AllowClobber -Scope CurrentUser
}
try {
    Import-Module ExchangeOnlineManagement -RequiredVersion $exoTarget -Force -ErrorAction Stop
} catch {
    Write-ErrorDetail $_; Stop-SetupLog; throw
}
Write-Host "  + ExchangeOnlineManagement $((Get-Module ExchangeOnlineManagement).Version) loaded" -ForegroundColor Green

# ========================================================
# STEP 2: CONNECT TO MICROSOFT 365
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 2: Connecting to Your Microsoft 365 Tenant" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Please sign in with your Global Administrator account..." -ForegroundColor Yellow

# Connect to Exchange Online FIRST (before Graph) to avoid MSAL assembly conflicts
Write-Host "`n  Connecting to Exchange Online..." -ForegroundColor White
try {
    Connect-ExchangeOnline -ShowBanner:$false -ErrorAction Stop
} catch {
    Write-ErrorDetail $_; Stop-SetupLog; throw
}
Write-Host "  + Exchange Online connected" -ForegroundColor Green

# Connect to Microsoft Graph
# Group.ReadWrite.All (delegated) is required for STEP 9d (Fabric admin API group):
# New-MgGroup / New-MgGroupMember / Get-MgGroupMemberAsServicePrincipal all need it. It is
# deliberately NOT requested here (least privilege) -- an operator who declines STEP 9d
# never grants group write access at all. STEP 9d requests it via incremental consent,
# right before it needs it, on the same signed-in operator.
Write-Host "  Connecting to Microsoft Graph..." -ForegroundColor White
Connect-MgGraph -Scopes "Application.ReadWrite.All", "RoleManagement.ReadWrite.Directory" -NoWelcome

$context = Get-MgContext
if (-not $context) {
    Write-Host "`n  X Failed to connect to Microsoft Graph." -ForegroundColor Red
    Write-Host "    Please ensure you have the Microsoft.Graph.Authentication module installed." -ForegroundColor Yellow
    Stop-SetupLog
    exit 1
}
try {
    $orgName = (Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/organization" -ErrorAction Stop).value[0].displayName
} catch {
    $orgName = $context.TenantId
    Write-Host "  Could not retrieve organization name, using Tenant ID instead." -ForegroundColor Yellow
    Write-ErrorDetail $_
}
Write-Host "  + Microsoft Graph connected -- Tenant: $orgName" -ForegroundColor Green

# ========================================================
# STEP 3: GENERATE SELF-SIGNED CERTIFICATE
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 3: Generating Secure Certificate" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Creating a certificate for auditor authentication..." -ForegroundColor White

$certName = "CN=M365-LOA-Audit-Cert"
$certStartDate = Get-Date
$certEndDate = $certStartDate.AddMonths(3)

$cert = New-SelfSignedCertificate -Subject $certName `
    -NotBefore $certStartDate `
    -NotAfter $certEndDate `
    -KeyExportPolicy Exportable `
    -KeySpec Signature `
    -KeyLength 2048 `
    -KeyAlgorithm RSA `
    -HashAlgorithm SHA256 `
    -CertStoreLocation "Cert:\CurrentUser\My"

Write-Host "  + Certificate generated successfully" -ForegroundColor Green
Write-Host "    Thumbprint: $($cert.Thumbprint)" -ForegroundColor Gray
Write-Host "    Valid until: $($certEndDate.ToString('MMMM dd, yyyy'))" -ForegroundColor Gray

$packageDir = ".\M365-LOA-Audit-Package"
if (-not (Test-Path $packageDir)) {
    New-Item -ItemType Directory -Path $packageDir -Force | Out-Null
}

$certPath = "$packageDir\M365-LOA-Audit-Cert.pfx"
$certPublicPath = "$packageDir\M365-LOA-Audit-Cert-Public.cer"

# NOTE (deep-review DR-022c, decision confirmed by Bruno 2026-07-19): this
# certificate's private key is DELIBERATELY left installed in this machine's
# CurrentUser\My store after this script exits -- there is no Remove-Item
# cleanup here and there must not be one added. The LOA audit is re-run
# multiple times across a single engagement using this same
# certificate/thumbprint; removing it from the store here would break every
# subsequent run. The generated App-Registration-Details.txt (STEP 11)
# discloses this to the customer; removing the certificate is a manual,
# customer-side decision at engagement close, not something this script does.
Export-PfxCertificate -Cert $cert -FilePath $certPath -Password $certificatePassword | Out-Null
Export-Certificate -Cert $cert -FilePath $certPublicPath | Out-Null

Write-Host "`n  Certificate files created:" -ForegroundColor White
Write-Host "  * $certPath (PRIVATE - Keep secure)" -ForegroundColor Yellow
Write-Host "  * $certPublicPath (PUBLIC - Reference only)" -ForegroundColor Green

# ========================================================
# STEP 4: CREATE APP REGISTRATION
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 4: Creating App Registration for Auditor" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

$existingApps = @(Get-MgApplication -Filter "displayName eq '$appDisplayName'" -ErrorAction SilentlyContinue)

if ($existingApps.Count -gt 0) {
    if ($existingApps.Count -gt 1) {
        Write-Host "  WARNING: $($existingApps.Count) apps found with name '$appDisplayName'" -ForegroundColor Yellow
        Write-Host "    Using the most recently created one. Consider removing duplicates in Azure Portal." -ForegroundColor Yellow
    }
    Write-Host "  An app with this name already exists" -ForegroundColor Yellow
    Write-Host "    This might be from a previous audit setup." -ForegroundColor Gray
    $useExisting = Read-Host "  Use existing app? (Y/N)"
    if (Test-YesAnswer $useExisting) {
        $app = ($existingApps | Sort-Object -Property CreatedDateTime -Descending)[0]
        Write-Host "  + Using existing app" -ForegroundColor Green
    } else {
        Write-Host "`n  Please either:" -ForegroundColor Yellow
        Write-Host "    1. Delete the existing app in Azure Portal, or" -ForegroundColor White
        Write-Host "    2. Change the app name in this script" -ForegroundColor White
        Write-Host "`n  Setup cancelled." -ForegroundColor Red
        Stop-SetupLog
        exit
    }
} else {
    $app = New-MgApplication -DisplayName $appDisplayName -SignInAudience "AzureADMyOrg"
    Write-Host "  + App Registration created successfully" -ForegroundColor Green

    Write-Host "  Waiting for Azure AD replication (10 seconds)..." -ForegroundColor Yellow
    Start-Sleep -Seconds 10
}

Write-Host "    App Name: $appDisplayName" -ForegroundColor Gray
Write-Host "    Application ID: $($app.AppId)" -ForegroundColor Gray
Write-Host "    Object ID: $($app.Id)" -ForegroundColor Gray

# ========================================================
# STEP 5: UPLOAD CERTIFICATE TO APP
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 5: Configuring Certificate Authentication" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# Pass raw DER-encoded certificate bytes — the Graph SDK handles Base64 encoding internally.
# Passing the Base64 string's ASCII bytes instead would double-encode the payload.
$newKeyCredential = @{
    Type = "AsymmetricX509Cert"
    Usage = "Verify"
    Key = $cert.GetRawCertData()
}

# Merge with existing key credentials to avoid silently removing other valid certs
try {
    # Graph returns the public key bytes only for an explicit projection.
    $registration = Get-MgApplication -ApplicationId $app.Id -Property KeyCredentials -ErrorAction Stop
    if (-not $registration -or @($registration.KeyCredentials | Where-Object { $_ -and -not $_.Key }).Count) {
        throw 'Cannot preserve existing credentials. Certificate upload stopped.'
    }
} catch { Write-ErrorDetail $_; Stop-SetupLog; throw }
$existingKeys = @($registration.KeyCredentials | Where-Object { $_ } | ForEach-Object {
    @{ Type = $_.Type; Usage = $_.Usage; Key = $_.Key; KeyId = $_.KeyId }
})
$mergedKeys = $existingKeys + $newKeyCredential
try {
    Update-MgApplication -ApplicationId $app.Id -KeyCredentials $mergedKeys -ErrorAction Stop
} catch { Write-ErrorDetail $_; Stop-SetupLog; throw }
Write-Host "  + Certificate uploaded to App Registration" -ForegroundColor Green
Write-Host "    This allows secure, password-less authentication" -ForegroundColor Gray

# ========================================================
# STEP 6: ADD MICROSOFT GRAPH API PERMISSIONS
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 6: Configuring API Permissions" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Adding Microsoft Graph API permissions..." -ForegroundColor White

# Use immutable AppId instead of displayName — display names can be localized in non-English/GCC tenants
$graphSP = Get-MgServicePrincipal -Filter "appId eq '00000003-0000-0000-c000-000000000000'" -Select "id,appRoles,appId"

$requiredResourceAccess = @{
    ResourceAppId = "00000003-0000-0000-c000-000000000000"
    ResourceAccess = @()
}

$permissionCount = 0
$permissionIds = @()

foreach ($permissionName in $graphPermissions) {
    $appRole = $graphSP.AppRoles | Where-Object { $_.Value -eq $permissionName }
    if ($appRole) {
        $requiredResourceAccess.ResourceAccess += @{
            Id = $appRole.Id
            Type = "Role"
        }
        $permissionIds += $appRole.Id
        # Finding 3: remember which name each AppRole GUID belongs to so STEP 8's per-ID
        # consent outcome can be recorded back against the permission name for STEP 11.
        $graphPermIdToName[$appRole.Id] = $permissionName
        $permissionCount++
        Write-Host "  + Added: $permissionName" -ForegroundColor Green
    } else {
        Write-Host "  ! Warning: Permission not found: $permissionName (may require tenant eligibility)" -ForegroundColor Yellow
    }
}

# Preserve unrelated declarations without adding them to the consent loop.
try {
    $registration = Get-MgApplication -ApplicationId $app.Id -ErrorAction Stop
    if (-not $registration) { throw 'Cannot read existing permission declarations.' }
} catch { Write-ErrorDetail $_; Stop-SetupLog; throw }
$existingResourceAccess = @(foreach ($resource in $registration.RequiredResourceAccess) {
    if ($resource.ResourceAppId -ne $requiredResourceAccess.ResourceAppId) { $resource; continue }
    foreach ($entry in $resource.ResourceAccess) {
        if (-not ($requiredResourceAccess.ResourceAccess | Where-Object { $_.Id -eq $entry.Id -and $_.Type -eq $entry.Type })) {
            $requiredResourceAccess.ResourceAccess += @{ Id = $entry.Id; Type = $entry.Type }
        }
    }
})
$mergedResourceAccess = @($existingResourceAccess) + $requiredResourceAccess
try {
    Update-MgApplication -ApplicationId $app.Id -RequiredResourceAccess $mergedResourceAccess -ErrorAction Stop
} catch { Write-ErrorDetail $_; Stop-SetupLog; throw }
Write-Host "`n  + $permissionCount Microsoft Graph permissions configured" -ForegroundColor Green

# ========================================================
# STEP 7: CREATE SERVICE PRINCIPAL & WAIT FOR REPLICATION
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 7: Creating Service Principal" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

$servicePrincipal = Get-MgServicePrincipal -Filter "appId eq '$($app.AppId)'" -ErrorAction SilentlyContinue

if (-not $servicePrincipal) {
    Write-Host "  Creating Service Principal..." -ForegroundColor White
    $servicePrincipal = New-MgServicePrincipal -AppId $app.AppId
    Write-Host "  + Service Principal created" -ForegroundColor Green

    Write-Host "`n  Waiting for Azure AD replication..." -ForegroundColor Yellow

    $maxWaitTime = 60
    $waitInterval = 5
    $elapsedTime = 0
    $spReady = $false
    $spLastProbeError = $null

    while ($elapsedTime -lt $maxWaitTime -and -not $spReady) {
        Start-Sleep -Seconds $waitInterval
        $elapsedTime += $waitInterval

        $spCheck = Get-MgServicePrincipal -Filter "appId eq '$($app.AppId)'" -ErrorAction SilentlyContinue

        if ($spCheck) {
            try {
                $null = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $spCheck.Id -ErrorAction Stop
                # Adopt the principal this loop just verified. A failed New-MgServicePrincipal
                # above returns $null instead of throwing (its errors are non-terminating and this
                # script runs under PowerShell's default 'Continue' preference), so without this
                # line the loop set $spReady = $true while $servicePrincipal stayed null, and every
                # later step -- consent, Exchange, Purview, Fabric, Security Reader -- ran against
                # a null principal. It stays AFTER the probe, inside the try: on the timeout path
                # a principal the probe never confirmed must not be adopted.
                $servicePrincipal = $spCheck
                $spReady = $true
                Write-Host "  + Service Principal is ready (took $elapsedTime seconds)" -ForegroundColor Green
            } catch {
                $spLastProbeError = $_
                Write-Host "  Waiting... ($elapsedTime seconds)" -ForegroundColor Yellow
            }
        }
    }

    if (-not $spReady) {
        Write-Host "  ! Service Principal may need more time to replicate" -ForegroundColor Yellow
        Write-Host "     Continuing anyway - consent may fail and require retry" -ForegroundColor Gray
        Write-ErrorDetail $spLastProbeError
    }

} else {
    Write-Host "  + Service Principal already exists" -ForegroundColor Green
    $spReady = $true
}

Write-Host "    Service Principal Object ID: $($servicePrincipal.Id)" -ForegroundColor Gray

# ========================================================
# STEP 8: GRANT ADMIN CONSENT AUTOMATICALLY
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 8: Granting Admin Consent" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

if (-not $spReady) {
    Write-Host "  ! Service Principal may not be fully ready" -ForegroundColor Yellow
    Write-Host "     Attempting consent anyway..." -ForegroundColor Gray
}

Write-Host "  Granting admin consent for Microsoft Graph permissions..." -ForegroundColor White

try {
    $consentGranted = 0
    $consentFailed = 0
    $failedPermissions = @()
    $firstConsentError = $null

    foreach ($permissionId in $permissionIds) {
        try {
            # Existing assignments can span several resources and pages.
            $existingGrant = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id -ErrorAction SilentlyContinue -All |
                Where-Object { $_.AppRoleId -eq $permissionId -and $_.ResourceId -eq $graphSP.Id }

            if (-not $existingGrant) {
                New-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id `
                    -PrincipalId $servicePrincipal.Id `
                    -ResourceId $graphSP.Id `
                    -AppRoleId $permissionId -ErrorAction Stop | Out-Null
                $consentGranted++
            } else {
                $consentGranted++
            }
            # Finding 3: record the confirmed grant against the permission NAME for STEP 11.
            $grantedName = $graphPermIdToName[$permissionId]
            if ($grantedName) { $graphPermGranted[$grantedName] = 'Granted' }
        } catch {
            $consentFailed++
            $failedPermissions += $permissionId
            if (-not $firstConsentError) { $firstConsentError = $_ }
        }
    }

    $unresolved = $graphPermissions.Count - $permissionIds.Count
    if ($consentFailed -eq 0 -and $unresolved -eq 0) {
        Write-Host "  + Admin consent granted successfully!" -ForegroundColor Green
        Write-Host "     All $consentGranted permissions consented" -ForegroundColor Gray
    } else {
        Write-Host "  ! Partial success: $consentGranted consented, $consentFailed failed, $unresolved unresolved" -ForegroundColor Yellow
        if ($consentFailed -gt 0) { Write-ErrorDetail $firstConsentError }

        if ($consentFailed -gt 0) {
            # Azure AD replication can take up to 2 minutes for new service principals.
            # Retry with increasing delays: 15s, 30s, 60s
            $retryDelays = @(15, 30, 60)
            $lastRetryError = $null
            foreach ($delay in $retryDelays) {
                if ($consentFailed -eq 0) { break }
                Write-Host "`n  Retrying $consentFailed failed permission(s) after ${delay}s wait (Azure AD replication) ..." -ForegroundColor Yellow
                Start-Sleep -Seconds $delay

                $retrySuccess = 0
                $stillFailed = @()
                foreach ($permissionId in $failedPermissions) {
                    try {
                        New-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id `
                            -PrincipalId $servicePrincipal.Id `
                            -ResourceId $graphSP.Id `
                            -AppRoleId $permissionId -ErrorAction Stop | Out-Null
                        $retrySuccess++
                        # Finding 3: record the confirmed retry grant against the permission name.
                        $grantedName = $graphPermIdToName[$permissionId]
                        if ($grantedName) { $graphPermGranted[$grantedName] = 'Granted' }
                    } catch {
                        $stillFailed += $permissionId
                        $lastRetryError = $_
                    }
                }

                if ($retrySuccess -gt 0) {
                    Write-Host "  + Retry successful for $retrySuccess permission(s)" -ForegroundColor Green
                    $consentGranted += $retrySuccess
                    $consentFailed -= $retrySuccess
                }
                $failedPermissions = $stillFailed
            }
        }

        if ($consentFailed -gt 0) {
            Write-Host "  ! Some permissions still need manual consent" -ForegroundColor Yellow
            Write-Host "     Total granted: $consentGranted of $($graphPermissions.Count)" -ForegroundColor Gray
            Write-ErrorDetail $lastRetryError
        }
    }

} catch {
    # Finding 3 (round 2): automatic consent threw ENTIRELY -- no per-permission success was
    # recorded, and the operator may complete admin consent in the PORTAL fallback below. Floor
    # every not-yet-granted permission to 'Unverified' so the details file never asserts a false
    # NOT GRANTED for a permission the manual step (or a prior run) may have granted; the STEP 8b
    # reconciliation pass then upgrades any it can confirm against the tenant.
    foreach ($permissionId in $permissionIds) {
        $unverName = $graphPermIdToName[$permissionId]
        if ($unverName -and $graphPermGranted[$unverName] -ne 'Granted') { $graphPermGranted[$unverName] = 'Unverified' }
    }
    Write-Host "  X Automatic consent failed: $($_.Exception.Message)" -ForegroundColor Red
    Write-ErrorDetail $_
    Write-Host "`n  This can happen if:" -ForegroundColor Yellow
    Write-Host "    - Service Principal is still replicating" -ForegroundColor Gray
    Write-Host "    - You don't have sufficient permissions" -ForegroundColor Gray

    $grantConsent = Read-Host "  Open Azure Portal to grant admin consent manually? (Y/N)"
    if (Test-YesAnswer $grantConsent) {
        $consentUrl = "https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/CallAnAPI/appId/$($app.AppId)"
        Start-Process $consentUrl
        Write-Host "`n  -> Opening Azure Portal..." -ForegroundColor Cyan
        Write-Host "  -> Click 'Grant admin consent for [Your Organization]'" -ForegroundColor Yellow
        Write-Host "  -> Click 'Yes' to confirm" -ForegroundColor Yellow
        Read-Host "`n  Press ENTER after granting consent to continue"
    } else {
        Write-Host "`n  ! WARNING: Admin consent not granted!" -ForegroundColor Red
        Write-Host "     Your auditor will not be able to connect until consent is granted." -ForegroundColor Yellow
    }
}

# ========================================================
# STEP 8b: RECONCILE GRAPH GRANTS AGAINST TENANT STATE
# ========================================================
# Finding 3 (cubic PR #108 round 2): STEP 8's automatic path can throw entirely, after which
# the operator completes admin consent in the PORTAL fallback -- but $graphPermGranted then
# holds no success record, so the details file (STEP 11) would report every permission NOT
# GRANTED though consent was just granted BY HAND. Reconcile against the actual tenant: query
# the service principal's appRoleAssignments ONCE and mark every permission found assigned as
# granted-verified (never DOWNGRADING a grant STEP 8 already recorded, to survive replication
# lag on a just-made assignment). If the reconciliation query itself FAILS, the still-ungranted
# permissions cannot be confirmed either way -- mark them 'Unverified' (rendered "NOT VERIFIED
# THIS RUN"), never a false NOT GRANTED after a possibly-successful manual consent, and never a
# false granted. Keys off $permissionIds / $graphPermIdToName, the SAME single source of truth
# STEP 8 uses, so the outcome map can never drift from the requested permission set.
Write-Host "`n  Verifying Graph permission grants against the tenant ..." -ForegroundColor White
try {
    $spGraphAssignments = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id -All -ErrorAction Stop
    $assignedGraphRoleIds = @($spGraphAssignments | Where-Object { $_.ResourceId -eq $graphSP.Id } | ForEach-Object { $_.AppRoleId })
    foreach ($permissionId in $permissionIds) {
        $reconName = $graphPermIdToName[$permissionId]
        if ($reconName -and $graphPermGranted[$reconName] -ne 'Granted' -and ($permissionId -in $assignedGraphRoleIds)) {
            $graphPermGranted[$reconName] = 'Granted'   # verified against tenant state
        }
    }
} catch {
    Write-Host "  ! Could not verify Graph permission grants against the tenant: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-ErrorDetail $_
    foreach ($permissionId in $permissionIds) {
        $reconName = $graphPermIdToName[$permissionId]
        if ($reconName -and $graphPermGranted[$reconName] -ne 'Granted') { $graphPermGranted[$reconName] = 'Unverified' }
    }
}

$confirmedCount = @($graphPermGranted.Values | Where-Object { $_ -eq 'Granted' }).Count
$failedCount = @($graphPermGranted.Values | Where-Object { $_ -eq 'Failed' }).Count
$unverifiedCount = @($graphPermGranted.Values | Where-Object { $_ -eq 'Unverified' }).Count
Write-Host "  Graph permissions: $confirmedCount granted, $failedCount failed, $unverifiedCount unverified" -ForegroundColor $(if ($failedCount + $unverifiedCount) { 'Yellow' } else { 'Green' })

# ========================================================
# STEP 9: EXCHANGE ONLINE PERMISSIONS
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 9: Configuring Exchange Online Read Only Access" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Exchange Online permissions are required for:" -ForegroundColor White
Write-Host "  - Mailbox type detection (User/Shared/Room/Equipment)" -ForegroundColor Gray
Write-Host "  - Litigation Hold status" -ForegroundColor Gray
Write-Host "  - Archive mailbox status" -ForegroundColor Gray
Write-Host "  - Defender for Office 365 policy coverage" -ForegroundColor Gray

$setupExchange = Read-Host "`n  Configure Exchange Online access now? (Y/N)"

if (Test-YesAnswer $setupExchange) {
    Write-Host "`n  Adding Exchange Online API permission..." -ForegroundColor Cyan

    # Get Exchange Online Service Principal
    # Use immutable AppId instead of displayName — display names can be localized in non-English/GCC tenants
    $exchangeSP = Get-MgServicePrincipal -Filter "appId eq '00000002-0000-0ff1-ce00-000000000000'" -ErrorAction SilentlyContinue

    if ($exchangeSP) {
        $exchangePermission = $exchangeSP.AppRoles | Where-Object { $_.Value -eq "Exchange.ManageAsApp" }

        if ($exchangePermission) {
            # Add Exchange permission to app
            $exchangeResourceAccess = @{
                ResourceAppId = $exchangeSP.AppId
                ResourceAccess = @(
                    @{
                        Id = $exchangePermission.Id
                        Type = "Role"
                    }
                )
            }

            $currentPermissions = (Get-MgApplication -ApplicationId $app.Id).RequiredResourceAccess
            # Merge idempotently — replace existing Exchange block or append if absent
            $exchangeAppId = $exchangeSP.AppId
            $existingExchange = $currentPermissions | Where-Object { $_.ResourceAppId -eq $exchangeAppId }
            if ($existingExchange) {
                # Merge role IDs into the existing block, deduplicating by Id
                $existingIds = @($existingExchange.ResourceAccess | ForEach-Object { $_.Id })
                foreach ($ra in $exchangeResourceAccess.ResourceAccess) {
                    if ($ra.Id -notin $existingIds) {
                        $existingExchange.ResourceAccess += $ra
                    }
                }
                $allPermissions = @($currentPermissions)
            } else {
                $allPermissions = @($currentPermissions) + $exchangeResourceAccess
            }
            # This only declares the permission on the app registration; the consent below is what
            # lets the app reach Exchange and is recorded on its own. A failure is reported here
            # instead of falling through to the success line (Graph reports it non-terminating).
            try {
                Update-MgApplication -ApplicationId $app.Id -RequiredResourceAccess $allPermissions -ErrorAction Stop
                Write-Host "  + Exchange.ManageAsApp permission added" -ForegroundColor Green
            } catch {
                Write-Host "  ! Could not add Exchange.ManageAsApp to the app registration's API permissions: $($_.Exception.Message)" -ForegroundColor Yellow
                Write-ErrorDetail $_
            }

            # Grant admin consent for Exchange
            Write-Host "  Granting admin consent for Exchange..." -ForegroundColor Cyan

            try {
                $existingExchangeAssignment = Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id -ErrorAction SilentlyContinue |
                    Where-Object { $_.AppRoleId -eq $exchangePermission.Id -and $_.ResourceId -eq $exchangeSP.Id }

                if (-not $existingExchangeAssignment) {
                    # -ErrorAction Stop: Graph reports a refused consent as a non-terminating error,
                    # which used to fall through to the success line below.
                    New-MgServicePrincipalAppRoleAssignment `
                        -ServicePrincipalId $servicePrincipal.Id `
                        -PrincipalId $servicePrincipal.Id `
                        -ResourceId $exchangeSP.Id `
                        -AppRoleId $exchangePermission.Id -ErrorAction Stop | Out-Null

                    Write-Host "  + Admin consent granted for Exchange.ManageAsApp" -ForegroundColor Green
                } else {
                    Write-Host "  + Exchange.ManageAsApp consent already granted" -ForegroundColor Green
                }
                $exchangeConsentGranted = 'Granted'

            } catch {
                Write-Warning "  Failed to grant Exchange consent automatically: $_"
                Write-ErrorDetail $_
                Write-Host "  Grant manually in Azure Portal: API permissions > Grant admin consent" -ForegroundColor Yellow
            }

            # A consent made or found above stands. Otherwise one read of the tenant decides, as
            # STEP 8b does for the Graph permissions: the consent listed means Granted (the grant
            # may have failed only because it already existed), none listed on a read that
            # succeeded means Failed, and a read that failed leaves it Unverified -- never a false
            # NOT GRANTED.
            if ($exchangeConsentGranted -ne 'Granted') {
                try {
                    $exchangeConsentFound = @(Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $servicePrincipal.Id -All -ErrorAction Stop |
                        Where-Object { $_.AppRoleId -eq $exchangePermission.Id -and $_.ResourceId -eq $exchangeSP.Id })
                    if ($exchangeConsentFound.Count -gt 0) { $exchangeConsentGranted = 'Granted' } else { $exchangeConsentGranted = 'Failed' }
                } catch {
                    $exchangeConsentGranted = 'Unverified'
                    Write-Host "  ! Could not confirm the Exchange.ManageAsApp consent: $($_.Exception.Message)" -ForegroundColor Yellow
                    Write-ErrorDetail $_
                }
            }
        }
    } else {
        Write-Host "  ! Could not find Office 365 Exchange Online service principal" -ForegroundColor Yellow
    }

    # ========================================================
    # Configure Exchange RBAC Roles
    # ========================================================

    Write-Host "`n  Configuring Exchange RBAC roles..." -ForegroundColor Cyan

    try {

        Write-Host "  Checking Exchange Service Principal..." -ForegroundColor White
        $exoServicePrincipal = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { $_.AppId -eq $app.AppId }

        if (-not $exoServicePrincipal) {
            Write-Host "  Creating Exchange Service Principal..." -ForegroundColor Yellow

            try {
                # -ServiceId is current; Microsoft plans to rename it to -ObjectId in a future update
                try {
                    New-ServicePrincipal -AppId $app.AppId -ServiceId $servicePrincipal.Id -ErrorAction Stop
                } catch [System.Management.Automation.ParameterBindingException] {
                    New-ServicePrincipal -AppId $app.AppId -ObjectId $servicePrincipal.Id -ErrorAction Stop
                }
                Write-Host "  + Exchange Service Principal created" -ForegroundColor Green

                Write-Host "  Waiting for Exchange replication (20 seconds)..." -ForegroundColor Yellow
                Start-Sleep -Seconds 20

                $exoServicePrincipal = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { $_.AppId -eq $app.AppId }

                if (-not $exoServicePrincipal) {
                    throw "Service Principal not found after creation. Try waiting 5-10 minutes and run the manual script."
                }

            } catch {
                # The rethrow below carries only the message; print the original record first.
                Write-ErrorDetail $_
                throw "Error creating Service Principal: $($_.Exception.Message)"
            }
        } else {
            Write-Host "  + Exchange Service Principal already exists" -ForegroundColor Green
        }

        $exoIdentity = $exoServicePrincipal.Identity
        $exoAppId = $exoServicePrincipal.AppId

        Write-Host "    Exchange SP Identity: $exoIdentity" -ForegroundColor Gray

        # ========================================================
        # ASSIGN REQUIRED ROLES FOR LICENSE OPTIMIZATION AUDIT
        # ========================================================
        # Roles come from the top-level $exoRoles single source of truth (see its
        # definition near $graphPermissions) so this grant loop and the STEP 11
        # customer details file can never disagree about what was assigned:
        #   View-Only Configuration -> MDO/ATP policy rules (Get-SafeLinksRule, ...)
        #   View-Only Recipients    -> Get-EXOMailbox: mailbox type, litigation hold, archive
        # (View-Only Retention Management is NOT here -- it is an S&C-store-only role granted
        #  by STEP 9c via a role group; see the $retention* variables and its own step.)

        $requiredRoles = $exoRoles

        Write-Host "`n  Assigning required Exchange roles..." -ForegroundColor White
        $successfulRoles = @()
        $failedRoles = @()

        foreach ($roleName in $requiredRoles) {
            Write-Host "    Checking role: $roleName" -ForegroundColor Gray

            $roleAssignment = Get-ManagementRoleAssignment -ErrorAction SilentlyContinue | Where-Object {
                $_.RoleAssignee -eq $exoIdentity -and
                $_.Role -eq $roleName
            }

            if (-not $roleAssignment) {
                Write-Host "    Assigning '$roleName' role..." -ForegroundColor Yellow

                try {
                    $assignment = New-ManagementRoleAssignment -Role $roleName -App $exoAppId -ErrorAction Stop
                    Write-Host "    + $roleName assigned successfully" -ForegroundColor Green
                    Write-Host "      Assignment Name: $($assignment.Name)" -ForegroundColor Gray
                    $successfulRoles += $roleName
                    $exoRoleGranted[$roleName] = 'Granted'   # Finding 3: confirmed grant for STEP 11

                } catch {
                    Write-Host "    ! Initial assignment failed, waiting 30 seconds and retrying..." -ForegroundColor Yellow
                    Write-ErrorDetail $_
                    Start-Sleep -Seconds 30

                    $exoServicePrincipal = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { $_.AppId -eq $app.AppId }
                    $exoAppId = $exoServicePrincipal.AppId

                    try {
                        $assignment = New-ManagementRoleAssignment -Role $roleName -App $exoAppId -ErrorAction Stop
                        Write-Host "    + $roleName assigned successfully on retry" -ForegroundColor Green
                        $successfulRoles += $roleName
                        $exoRoleGranted[$roleName] = 'Granted'   # Finding 3: confirmed grant for STEP 11
                    } catch {
                        Write-Host "    X Failed to assign $roleName : $($_.Exception.Message)" -ForegroundColor Red
                        Write-ErrorDetail $_
                        $failedRoles += $roleName
                        $exoRoleGranted[$roleName] = 'Failed'   # Finding 2: OBSERVED failure -> NOT GRANTED (not merely unverified)
                    }
                }
            } else {
                Write-Host "    + $roleName already assigned" -ForegroundColor Green
                $successfulRoles += $roleName
                $exoRoleGranted[$roleName] = 'Granted'   # Finding 3: already present == granted
            }
        }

        if ($failedRoles.Count -eq 0) {
            Write-Host "`n  + Exchange Online configuration complete!" -ForegroundColor Green
            Write-Host "    Roles assigned: $($successfulRoles -join ', ')" -ForegroundColor Gray
        } else {
            Write-Host "`n  ! Partial success:" -ForegroundColor Yellow
            Write-Host "    Assigned: $($successfulRoles -join ', ')" -ForegroundColor Green
            Write-Host "    Failed: $($failedRoles -join ', ')" -ForegroundColor Red
            throw "Not all roles were assigned successfully"
        }

    } catch {
        # The operator asked for this step and it failed. A role the loop above never reached
        # (the Exchange service principal could not be created or found first) was not skipped
        # or declined -- the only meaning 'Unverified' has here -- so it is recorded as the
        # failure it is, as STEP 9c and 9d record theirs. A role the loop settled keeps its
        # outcome.
        foreach ($unreachedRole in $exoRoles) {
            if ($exoRoleGranted[$unreachedRole] -eq 'Unverified') { $exoRoleGranted[$unreachedRole] = 'Failed' }
        }
        Write-Host "`n  X Automatic Exchange configuration failed" -ForegroundColor Red
        Write-Host "     Error: $($_.Exception.Message)" -ForegroundColor Gray
        Write-ErrorDetail $_

        # Save manual instructions to a file
        $exchangeManualScript = @"
# ========================================================
# MANUAL EXCHANGE RBAC CONFIGURATION
# Run this script if automatic setup failed
# ========================================================

# Ensure module is installed and imported
Write-Host "Checking ExchangeOnlineManagement module..." -ForegroundColor Yellow
if (-not (Get-Module -ListAvailable -Name ExchangeOnlineManagement)) {
    Write-Host "Installing ExchangeOnlineManagement module..." -ForegroundColor Yellow
    Install-Module -Name ExchangeOnlineManagement -Force -AllowClobber
}

Import-Module ExchangeOnlineManagement
Write-Host "+ Module loaded" -ForegroundColor Green

# Connect to Exchange Online
Write-Host "`nConnecting to Exchange Online..." -ForegroundColor Yellow
Connect-ExchangeOnline

# Your App Details
`$AppId = "$($app.AppId)"
`$ServicePrincipalObjectId = "$($servicePrincipal.Id)"

Write-Host "`nChecking if Service Principal exists in Exchange..." -ForegroundColor Yellow
`$sp = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { `$_.AppId -eq `$AppId }

if (-not `$sp) {
    Write-Host "Creating Service Principal..." -ForegroundColor Yellow
    try { New-ServicePrincipal -AppId `$AppId -ServiceId `$ServicePrincipalObjectId }
    catch [System.Management.Automation.ParameterBindingException] { New-ServicePrincipal -AppId `$AppId -ObjectId `$ServicePrincipalObjectId }

    Write-Host "Waiting 30 seconds for replication..." -ForegroundColor Yellow
    Start-Sleep -Seconds 30

    `$sp = Get-ServicePrincipal | Where-Object { `$_.AppId -eq `$AppId }
}

if (`$sp) {
    Write-Host "Service Principal found:" -ForegroundColor Green
    `$sp | Format-List AppId, DisplayName, Identity

    `$exoAppId = `$sp.AppId

    # Assign required roles for License Optimization Audit
    Write-Host "`nAssigning 'View-Only Configuration' role (MDO/ATP policies)..." -ForegroundColor Yellow
    try {
        New-ManagementRoleAssignment -Role 'View-Only Configuration' -App `$exoAppId -ErrorAction Stop
        Write-Host "+ View-Only Configuration assigned" -ForegroundColor Green
    } catch {
        Write-Host "! View-Only Configuration failed or already exists: `$_" -ForegroundColor Yellow
    }

    Write-Host "`nAssigning 'View-Only Recipients' role (mailbox properties)..." -ForegroundColor Yellow
    try {
        New-ManagementRoleAssignment -Role 'View-Only Recipients' -App `$exoAppId -ErrorAction Stop
        Write-Host "+ View-Only Recipients assigned" -ForegroundColor Green
    } catch {
        Write-Host "! View-Only Recipients failed or already exists: `$_" -ForegroundColor Yellow
    }

    Write-Host "`nVerifying Exchange assignments..." -ForegroundColor Yellow
    Get-ManagementRoleAssignment | Where-Object { `$_.RoleAssignee -eq `$sp.Identity } | Format-Table Role, RoleAssignee, Name

    Write-Host "`n+ Exchange role assignments complete!" -ForegroundColor Green
} else {
    Write-Host "X Service Principal still not found. Please wait 5-10 minutes and try again." -ForegroundColor Red
}

# ========================================================
# Purview retention read access (Security & Compliance role group)
# ========================================================
# View-Only Retention Management exists ONLY in the Security & Compliance role store
# (NOT Exchange Online's), so it is granted via a role group in a Connect-IPPSSession
# session -- New-ManagementRoleAssignment cannot find it in the Exchange session.
Write-Host "`nGranting Purview retention read access (Security & Compliance)..." -ForegroundColor Yellow
try {
    Connect-IPPSSession -ShowBanner:`$false -ErrorAction Stop

    `$scSp = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { `$_.AppId -eq `$AppId }
    if (-not `$scSp) {
        Write-Host "Creating Security & Compliance service principal..." -ForegroundColor Yellow
        # -ObjectId takes the Entra enterprise-app object id; -DisplayName is required so the
        # role group can later reference the principal (an empty DisplayName breaks membership).
        New-ServicePrincipal -AppId `$AppId -ObjectId `$ServicePrincipalObjectId -DisplayName "$appDisplayName" -ErrorAction Stop | Out-Null
        Start-Sleep -Seconds 20
        `$scSp = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { `$_.AppId -eq `$AppId }
    }

    # The S&C store assigns its OWN ObjectId (distinct from the Entra object id and the AppId);
    # role-group membership must use it.
    `$scObjectId = `$scSp.ObjectId

    `$rg = Get-RoleGroup -Identity "M365-LOA Retention Readers" -ErrorAction SilentlyContinue
    if (-not `$rg) {
        # -DisplayName is mandatory: a role group created with -Name only has an empty
        # DisplayName and every later modification fails ("DisplayName can't be empty").
        New-RoleGroup -Name "M365-LOA Retention Readers" -DisplayName "M365-LOA Retention Readers" -Description "Read-only retention policy access for the M365 License Optimization Audit app" -Roles "View-Only Retention Management" -Members `$scObjectId -ErrorAction Stop | Out-Null
        Write-Host "+ Retention role group created with the app as a member" -ForegroundColor Green
    } else {
        try {
            Add-RoleGroupMember -Identity "M365-LOA Retention Readers" -Member `$scObjectId -ErrorAction Stop
            Write-Host "+ App added to the retention role group" -ForegroundColor Green
        } catch {
            Write-Host "  (app already a member, or: `$_)" -ForegroundColor Gray
        }
    }

    Get-RoleGroupMember "M365-LOA Retention Readers" | Format-Table Name, RecipientType
    Write-Host "+ Purview retention read access granted" -ForegroundColor Green
} catch {
    Write-Host "! Retention role-group grant failed: `$_" -ForegroundColor Yellow
}
"@

        # Written next to this setup script ($setupScriptDir, see SETUP LOG). ".\" was the
        # directory the operator launched from, so the old relative path dropped a stray file
        # there -- the repository root when run as the README documents. Not into the auditor
        # package either: this script is for the customer's Exchange administrator, not the
        # auditor. The write sits in its own try so a folder that cannot be written is reported
        # instead of announcing a file that does not exist.
        $manualScriptPath = Join-Path $setupScriptDir 'LOA-Exchange-Manual-Setup.ps1'
        try {
            $exchangeManualScript | Out-File -LiteralPath $manualScriptPath -Encoding UTF8 -ErrorAction Stop

            Write-Host "`n  MANUAL SETUP SCRIPT CREATED" -ForegroundColor Yellow
            Write-Host "     Location: $manualScriptPath" -ForegroundColor White
            Write-Host "`n  ACTION REQUIRED:" -ForegroundColor Yellow
            Write-Host "     1. Ensure ExchangeOnlineManagement module is installed" -ForegroundColor White
            Write-Host "     2. Wait 5-10 minutes for Azure AD to sync with Exchange" -ForegroundColor White
            Write-Host "     3. Run the manual setup script:" -ForegroundColor White
            Write-Host "        & `"$manualScriptPath`"" -ForegroundColor Cyan
        } catch {
            Write-Host "`n  ! Could not write the manual setup script to $manualScriptPath : $($_.Exception.Message)" -ForegroundColor Yellow
            Write-ErrorDetail $_
            Write-Host "     Grant the roles manually instead -- App-Registration-Details.txt lists the commands." -ForegroundColor Yellow
        }
    }
}

# ========================================================
# STEP 9c: PURVIEW RETENTION READ ACCESS (SECURITY & COMPLIANCE)
# ========================================================
# View-Only Retention Management exists ONLY in the Security & Compliance role store,
# NOT in Exchange Online's, so it cannot be granted with New-ManagementRoleAssignment in
# the Connect-ExchangeOnline session (that fails on a real tenant with "The 'View-Only
# Retention Management' management role can't be found" -- live-tenant disproof). It is
# granted here via a Security & Compliance role group in a Connect-IPPSSession session,
# following Microsoft's documented model (live-verified end-to-end):
#   1. Ensure the app has a service principal in the S&C store (separate from the Exchange
#      store's). New-ServicePrincipal -AppId <clientId> -ObjectId <Entra enterprise-app
#      object id = $servicePrincipal.Id from STEP 7> -DisplayName <app>. The S&C store then
#      assigns its OWN ObjectId, distinct from both the Entra object id and the AppId; every
#      later command must use that S&C-store ObjectId (read back via Get-ServicePrincipal).
#   2. Create a role group carrying the View-Only Retention Management role with the app's
#      S&C-store service principal as a member. New-RoleGroup ... -DisplayName ... -Roles ...
#      -Members <S&C ObjectId>. -DisplayName is MANDATORY in practice: a role group created
#      with -Name only has an empty DisplayName and every later modification (e.g.
#      Add-RoleGroupMember) fails with "DisplayName can't be empty". Creating with -Members
#      in one shot avoids a separate Add-RoleGroupMember call.
# This step is independent of STEP 9 (Exchange) -- it has its own prompt and its own
# Security & Compliance session.

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 9c: Configuring Purview Retention Read Access" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Grants the app read-only visibility of Microsoft Purview retention" -ForegroundColor White
Write-Host "policies (Get-RetentionCompliancePolicy) via a Security & Compliance" -ForegroundColor White
Write-Host "role group. This is separate from the Exchange Online roles above." -ForegroundColor White

$setupRetention = Read-Host "`n  Configure Purview retention access now? (Y/N)"

if (Test-YesAnswer $setupRetention) {
    try {
        Write-Host "`n  Connecting to Security & Compliance PowerShell..." -ForegroundColor White
        Connect-IPPSSession -ShowBanner:$false -ErrorAction Stop
        Write-Host "  + Security & Compliance connected" -ForegroundColor Green

        # 1. Ensure the app's service principal exists in the S&C role store.
        $scServicePrincipal = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { $_.AppId -eq $app.AppId }

        if (-not $scServicePrincipal) {
            Write-Host "  Creating Security & Compliance service principal..." -ForegroundColor Yellow
            # -ObjectId takes the Entra enterprise-application object id ($servicePrincipal.Id,
            # the Graph SP object id created in STEP 7). -DisplayName is required so the role
            # group can reference the principal without a DisplayName-empty failure.
            New-ServicePrincipal -AppId $app.AppId -ObjectId $servicePrincipal.Id -DisplayName $appDisplayName -ErrorAction Stop | Out-Null
            Write-Host "  Waiting for Security & Compliance replication (20 seconds)..." -ForegroundColor Yellow
            Start-Sleep -Seconds 20
            $scServicePrincipal = Get-ServicePrincipal -ErrorAction SilentlyContinue | Where-Object { $_.AppId -eq $app.AppId }
            if (-not $scServicePrincipal) {
                throw "Security & Compliance service principal not found after creation. Wait 5-10 minutes and grant retention access manually (see the manual hint in App-Registration-Details.txt)."
            }
        } else {
            Write-Host "  + Security & Compliance service principal already exists" -ForegroundColor Green
        }

        # The S&C store assigns its OWN ObjectId, distinct from the Entra object id and the
        # AppId. Every later command (role-group membership) must use THIS ObjectId.
        $scObjectId = $scServicePrincipal.ObjectId
        Write-Host "    S&C service principal ObjectId: $scObjectId" -ForegroundColor Gray

        # 2. Ensure the retention role group exists with the app as a member.
        $retentionRoleGroup = Get-RoleGroup -Identity $retentionRoleGroupName -ErrorAction SilentlyContinue

        if (-not $retentionRoleGroup) {
            Write-Host "  Creating role group '$retentionRoleGroupName' ($retentionRoleName)..." -ForegroundColor Yellow
            # -DisplayName is MANDATORY (see the step header) and -Members creates the
            # membership in one shot, avoiding a separate Add-RoleGroupMember.
            New-RoleGroup -Name $retentionRoleGroupName `
                -DisplayName $retentionRoleGroupName `
                -Description "Read-only retention policy access for the M365 License Optimization Audit app" `
                -Roles $retentionRoleName `
                -Members $scObjectId -ErrorAction Stop | Out-Null
            Write-Host "  + Role group created with the app as a member" -ForegroundColor Green
        } else {
            Write-Host "  + Role group '$retentionRoleGroupName' already exists" -ForegroundColor Green
            $existingMember = Get-RoleGroupMember -Identity $retentionRoleGroupName -ErrorAction SilentlyContinue |
                Where-Object { $_.Guid -eq $scObjectId -or $_.Identity -eq $scObjectId -or $_.Name -eq $scObjectId }
            if (-not $existingMember) {
                try {
                    Add-RoleGroupMember -Identity $retentionRoleGroupName -Member $scObjectId -ErrorAction Stop
                    Write-Host "  + App added as a member of the role group" -ForegroundColor Green
                } catch {
                    Write-Host "  + App already a member (or add reported: $($_.Exception.Message))" -ForegroundColor Gray
                    Write-ErrorDetail $_
                }
            } else {
                Write-Host "  + App already a member of the role group" -ForegroundColor Green
            }
        }

        # 3. Verify membership -- 'Granted' is only ever an OBSERVED state (cubic PR #109 P2):
        #    the Add-RoleGroupMember catch above deliberately swallows ambiguous
        #    already-a-member errors, so this verification query is the sole arbiter.
        #    Live-verified member shape: the app appears with Name = its display name and
        #    RecipientType MailUser; Guid/Identity matched defensively as fallbacks.
        $retentionMemberQueryError = $null
        $retentionMembers = @(Get-RoleGroupMember -Identity $retentionRoleGroupName -ErrorAction SilentlyContinue -ErrorVariable retentionMemberQueryError)
        Write-Host "  Role group members:" -ForegroundColor Gray
        $retentionMembers | ForEach-Object { Write-Host "    * $($_.Name) ($($_.RecipientType))" -ForegroundColor Gray }
        $retentionAppMember = $retentionMembers | Where-Object {
            $_.Name -eq $appDisplayName -or $_.DisplayName -eq $appDisplayName -or
            "$($_.Guid)" -eq "$scObjectId" -or "$($_.Identity)" -eq "$scObjectId" -or $_.Name -eq "$scObjectId"
        } | Select-Object -First 1

        if ($retentionAppMember) {
            $retentionRoleGranted = 'Granted'   # OBSERVED: the app is a member of the role group
            Write-Host "`n  + Purview retention read access configured" -ForegroundColor Green
        } elseif ($retentionMemberQueryError) {
            # The membership query itself failed -- state not observed either way.
            $retentionRoleGranted = 'Unverified'
            Write-Host "`n  ! Could not verify role-group membership (query failed: $($retentionMemberQueryError[0].Exception.Message))" -ForegroundColor Yellow
            Write-ErrorDetail $retentionMemberQueryError[0]
            Write-Host "     Verify manually: Get-RoleGroupMember -Identity '$retentionRoleGroupName'" -ForegroundColor Gray
        } else {
            # Query succeeded and the app is NOT among the members -- an observed failure.
            $retentionRoleGranted = 'Failed'
            Write-Host "`n  X App is not a member of '$retentionRoleGroupName' after the grant attempt" -ForegroundColor Red
            Write-Host "     Add manually via Security & Compliance PowerShell (Connect-IPPSSession):" -ForegroundColor Yellow
            Write-Host "       Add-RoleGroupMember -Identity '$retentionRoleGroupName' -Member '$scObjectId'" -ForegroundColor Gray
        }

    } catch {
        $retentionRoleGranted = 'Failed'    # OBSERVED failure -> NOT GRANTED (not merely unverified)
        Write-Host "`n  X Purview retention configuration failed" -ForegroundColor Red
        Write-Host "     Error: $($_.Exception.Message)" -ForegroundColor Gray
        Write-ErrorDetail $_
        Write-Host "     Grant manually via Security & Compliance PowerShell (Connect-IPPSSession):" -ForegroundColor Yellow
        Write-Host "       New-ServicePrincipal -AppId $($app.AppId) -ObjectId $($servicePrincipal.Id) -DisplayName '$appDisplayName'   (if absent)" -ForegroundColor Gray
        Write-Host "       New-RoleGroup -Name '$retentionRoleGroupName' -DisplayName '$retentionRoleGroupName' -Roles '$retentionRoleName' -Members <S&C ObjectId from Get-ServicePrincipal>" -ForegroundColor Gray
    }
} else {
    # $retentionRoleGranted stays 'Unverified' -- the step was declined, so the role's state
    # was never observed; the details file will say NOT VERIFIED THIS RUN, never NOT GRANTED.
    Write-Host "`n  Skipped -- retention access can be granted later via Security & Compliance PowerShell." -ForegroundColor Yellow
}

# ========================================================
# STEP 9d: CONFIGURE FABRIC / POWER BI READ-ONLY ADMIN API GROUP
# ========================================================
# See the $fabricGroupName / $fabricGroupState comment block above for the
# facts this step is built on. A failure here must NOT abort the script --
# the rest of the auditor package is still valid without Power BI activity
# evidence, so this step is wrapped in its own try/catch and only prints the
# manual remediation steps on failure.

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 9d: Configuring Fabric / Power BI Read-Only Admin API Group" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Creates (or reuses) the security group '$fabricGroupName' and adds" -ForegroundColor White
Write-Host "the app's service principal as a member. A Fabric administrator must" -ForegroundColor White
Write-Host "still enable the matching tenant setting manually (see the details file)." -ForegroundColor White

$setupFabricGroup = Read-Host "`n  Create/reuse the Fabric admin API security group now? (Y/N)"

if (Test-YesAnswer $setupFabricGroup) {
    # The three Graph READS in this step (the group lookup, the pre-add membership probe and
    # the post-add verification) carry -ErrorAction Stop inside their own try/catch. Under
    # SilentlyContinue a transient read failure was INDISTINGUISHABLE from an observed
    # absence: a failed lookup read as "no such group" and created a DUPLICATE one, and a
    # failed verification read as "not a member" and rendered [NOT CREATED] in the details
    # file for a group the service principal really was in. A failed read is now
    # 'Unverified' (the state was never observed this run); 'Failed' stays reserved for an
    # attempted create/add that threw, or for an observed non-membership after a SUCCESSFUL
    # verification read.
    $fabricGroupMatches = @()
    $fabricLookupOk = $false
    try {
        # Group.ReadWrite.All is requested here via incremental consent, not at the initial
        # sign-in, so an operator who answers N above never grants group write access at all
        # (least privilege). This re-prompts the SAME signed-in operator; the earlier scopes
        # are repeated so the session keeps them alongside the new one. A declined/failed
        # consent falls into the catch below, same as a failed lookup -- the state was never
        # observed, so it lands on 'Unverified', not 'Failed'.
        Connect-MgGraph -Scopes "Application.ReadWrite.All", "RoleManagement.ReadWrite.Directory", "Group.ReadWrite.All" -NoWelcome -ErrorAction Stop

        # displayName is NOT unique in Entra -- the filter can return several groups, and an
        # array would then be passed to $fabricGroup.Id (which yields an array, breaking every
        # later -GroupId call). Take the first match deterministically and say so, rather than
        # silently picking one of N.
        $fabricGroupMatches = @(Get-MgGroup -Filter "displayName eq '$fabricGroupName'" -All -ErrorAction Stop)
        $fabricLookupOk = $true
    } catch {
        # The lookup itself failed, so an EMPTY result was never observed -- creating the group
        # from here could duplicate one that already exists. Leave the state unobserved.
        $fabricGroupState = 'Unverified'
        Write-Host "`n  ! Could not look up the security group '$fabricGroupName' -- the Graph read failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-ErrorDetail $_
        Write-Host "     Create or verify the group manually in Entra: Groups > New group (Security) > '$fabricGroupName'," -ForegroundColor Yellow
        Write-Host "     then add the app's service principal ($($servicePrincipal.Id)) as a member." -ForegroundColor Gray
    }

    if ($fabricLookupOk) {
        try {
            # displayName matches can include a group of the wrong TYPE for this step -- a
            # mail-enabled security group is fine to reuse (it is still a security group), but
            # a Microsoft 365 / Unified group must never be treated as it: reuse a same-named
            # match ONLY when it is security-enabled and not Unified.
            $fabricGroupSecurityMatches = @($fabricGroupMatches | Where-Object {
                $_.SecurityEnabled -eq $true -and -not (@($_.GroupTypes) -contains 'Unified')
            })

            if ($fabricGroupMatches.Count -gt 0 -and $fabricGroupSecurityMatches.Count -eq 0) {
                # An OBSERVED match exists but none of it is a usable security group -- never
                # create a duplicate beside it; hand this back to a human instead. This is a
                # distinct, OBSERVED outcome (a real conflicting group was found), not an
                # unmeasured 'Unverified' -- it gets its own state so the details file can say
                # so plainly instead of reading like a maybe.
                $fabricGroupState = 'Conflict'
                Write-Host "`n  ! A group named '$fabricGroupName' already exists but is not a security group (or is a Microsoft 365 / Unified group) -- this must be resolved manually rather than creating a duplicate. Rename or repurpose the existing group in Entra, or delete it, then re-run this step." -ForegroundColor Yellow
            } else {
                if ($fabricGroupSecurityMatches.Count -gt 1) {
                    Write-Host "  ! $($fabricGroupSecurityMatches.Count) security groups are named '$fabricGroupName' -- using the first match ($($fabricGroupSecurityMatches[0].Id))" -ForegroundColor Yellow
                }
                $fabricGroup = $fabricGroupSecurityMatches | Select-Object -First 1

                if (-not $fabricGroup) {
                    # An OBSERVED empty result from a read that succeeded -- safe to create.
                    Write-Host "`n  Creating security group '$fabricGroupName'..." -ForegroundColor Yellow
                    $fabricGroup = New-MgGroup -DisplayName $fabricGroupName -MailEnabled:$false -SecurityEnabled:$true -MailNickname 'M365-LOA-Fabric-Admin-API' -ErrorAction Stop
                    Write-Host "  + Security group created" -ForegroundColor Green
                } else {
                    Write-Host "  + Security group '$fabricGroupName' already exists" -ForegroundColor Green
                }

                # -All: without it Get-MgGroupMemberAsServicePrincipal returns only the first
                # page, so a service principal already sitting on a later page reads as absent
                # -- the add is retried every run and, worse, the verification query below
                # would report Failed on a group the SP really is in.
                $fabricExistingMember = $null
                try {
                    $fabricExistingMember = Get-MgGroupMemberAsServicePrincipal -GroupId $fabricGroup.Id -All -ErrorAction Stop |
                        Where-Object { $_.Id -eq $servicePrincipal.Id }
                } catch {
                    # A failed probe is not an observed absence -- fall through to the add attempt
                    # (whose catch tolerates an already-a-member report) and let the verification
                    # read below be the sole arbiter of the state.
                    Write-Host "  ! Could not read the group's members -- the Graph read failed: $($_.Exception.Message); attempting the add anyway" -ForegroundColor Yellow
                    Write-ErrorDetail $_
                }

                if (-not $fabricExistingMember) {
                    try {
                        New-MgGroupMember -GroupId $fabricGroup.Id -DirectoryObjectId $servicePrincipal.Id -ErrorAction Stop
                        Write-Host "  + Service principal added as a member" -ForegroundColor Green
                    } catch {
                        # Tolerate an "already a member" race/report -- the verification query below
                        # is the sole arbiter of the final state, same idiom as STEP 9c's role group.
                        Write-Host "  + Service principal already a member (or add reported: $($_.Exception.Message))" -ForegroundColor Gray
                        Write-ErrorDetail $_
                    }
                } else {
                    Write-Host "  + Service principal already a member of the group" -ForegroundColor Green
                }

                # Verify membership -- 'Granted' is only ever an OBSERVED state, same as STEP 9c:
                # the New-MgGroupMember catch above deliberately swallows ambiguous already-a-
                # member errors, so this query is the sole arbiter of the final outcome.
                try {
                    $fabricVerifyMember = Get-MgGroupMemberAsServicePrincipal -GroupId $fabricGroup.Id -All -ErrorAction Stop |
                        Where-Object { $_.Id -eq $servicePrincipal.Id }

                    if ($fabricVerifyMember) {
                        $fabricGroupState = 'Granted'   # OBSERVED: the group exists and the SP is a member
                        Write-Host "`n  + Fabric admin API security group configured" -ForegroundColor Green
                    } else {
                        $fabricGroupState = 'Failed'    # OBSERVED non-membership after a read that succeeded
                        Write-Host "`n  X Service principal is not a member of '$fabricGroupName' after the attempt" -ForegroundColor Red
                        Write-Host "     Add manually: New-MgGroupMember -GroupId $($fabricGroup.Id) -DirectoryObjectId $($servicePrincipal.Id)" -ForegroundColor Gray
                    }
                } catch {
                    # The verification read failed, so membership was never observed either way --
                    # that is not a NOT CREATED outcome.
                    $fabricGroupState = 'Unverified'
                    Write-Host "`n  ! Could not verify group membership -- the Graph read failed: $($_.Exception.Message)" -ForegroundColor Yellow
                    Write-ErrorDetail $_
                    Write-Host "     Verify manually in Entra that the app's service principal ($($servicePrincipal.Id)) is a member of '$fabricGroupName'," -ForegroundColor Yellow
                    Write-Host "     or add it: New-MgGroupMember -GroupId $($fabricGroup.Id) -DirectoryObjectId $($servicePrincipal.Id)" -ForegroundColor Gray
                }
            }
        } catch {
            $fabricGroupState = 'Failed'    # OBSERVED failure -- the create/add attempt itself threw
            Write-Host "`n  X Fabric admin API security group setup failed" -ForegroundColor Red
            Write-Host "     Error: $($_.Exception.Message)" -ForegroundColor Gray
            Write-ErrorDetail $_
            Write-Host "     Create/join manually in Entra: Groups > New group (Security) > '$fabricGroupName'," -ForegroundColor Yellow
            Write-Host "     then add the app's service principal ($($servicePrincipal.Id)) as a member." -ForegroundColor Gray
        }
    }
} else {
    # $fabricGroupState stays 'Unverified' -- the step was declined, so the group's state was
    # never observed; the details file will say NOT VERIFIED THIS RUN, never NOT CREATED.
    Write-Host "`n  Skipped -- the Fabric admin API group can be created/joined manually later." -ForegroundColor Yellow
}

# ========================================================
# STEP 10: ASSIGN AZURE AD ROLES (Security Reader)
# ========================================================
# OPEN QUESTION (deep-review DR-022b, decision D5, 2026-07-19): no scenario or
# collector module in this repo currently reads anything gated behind the
# Security Reader directory role (grep-confirmed against modules/ and
# scenarios/ -- the string "Security Reader" appears nowhere else in this
# codebase). It is kept here pending an explicit least-privilege review --
# possibly belt-and-braces against the intermittent 403s Directory.Read.All
# was separately added to cover -- rather than removed now. Do not remove
# without Bruno's explicit confirmation.

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 10: Assigning Azure AD Security Reader Role" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Security Reader provides read access to security reports and sign-in data." -ForegroundColor White

try {
    $secReaderTemplate = Get-MgDirectoryRoleTemplate | Where-Object { $_.DisplayName -eq "Security Reader" }

    if ($secReaderTemplate) {
        # Check if the role is activated
        $activatedRole = Get-MgDirectoryRole -Filter "roleTemplateId eq '$($secReaderTemplate.Id)'" -ErrorAction SilentlyContinue

        if (-not $activatedRole) {
            $activatedRole = New-MgDirectoryRole -RoleTemplateId $secReaderTemplate.Id
            Write-Host "  + Security Reader role activated" -ForegroundColor Green
        }

        # Check if already assigned
        $existingMembers = Get-MgDirectoryRoleMember -DirectoryRoleId $activatedRole.Id -ErrorAction SilentlyContinue
        $alreadyAssigned = $existingMembers | Where-Object { $_.Id -eq $servicePrincipal.Id }

        if (-not $alreadyAssigned) {
            $memberBody = @{
                "@odata.id" = "https://graph.microsoft.com/v1.0/directoryObjects/$($servicePrincipal.Id)"
            }
            New-MgDirectoryRoleMemberByRef -DirectoryRoleId $activatedRole.Id -BodyParameter $memberBody -ErrorAction Stop
            Write-Host "  + Security Reader role assigned to app" -ForegroundColor Green
        } else {
            Write-Host "  + Security Reader already assigned" -ForegroundColor Green
        }
    } else {
        Write-Host "  ! Security Reader role template not found" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  ! Failed to assign Security Reader: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-ErrorDetail $_
    Write-Host "     Assign manually in Azure Portal: Roles and administrators > Security Reader > Add assignment" -ForegroundColor Gray
}

# ========================================================
# STEP 11: CREATE AUDITOR PACKAGE
# ========================================================

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "STEP 11: Creating Auditor Package" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# Create connection config JSON — auto-detected by Get-M365LicenseOptimizationReport.ps1
$connectionConfig = @{
    ClientId              = $app.AppId
    TenantId              = $context.TenantId
    CertificateThumbprint = $cert.Thumbprint
    Organization          = $orgName
    Created               = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
}
$connectionConfig | ConvertTo-Json | Out-File -FilePath "$packageDir\LOA-Connection.json" -Encoding UTF8
Write-Host "  + Connection config saved (LOA-Connection.json)" -ForegroundColor Green

# Create App Registration Details file
#
# Build the Graph-permissions list by iterating $graphPermissions itself
# (the exact array STEP 6 used to request the grant) instead of a hand
# maintained copy -- see the DR-022a comment above $graphPermissionDescriptions
# for why the old hardcoded copy was wrong (it had silently dropped 2 of 13
# permissions).
# Finding 3 (cubic PR #108, round 2): render each line from the GRANT OUTCOME map, not from
# mere membership in $graphPermissions. THREE states -- a confirmed grant renders clean; an
# OBSERVED failure ('Failed') is marked NOT GRANTED with a manual remediation; an unconfirmable
# state ('Unverified' -- STEP 8 threw / manual portal fallback / the STEP 8b reconciliation
# query failed) is marked NOT VERIFIED THIS RUN, never a false NOT GRANTED after a possibly-
# successful manual consent. Still iterates $graphPermissions itself, so the single-source-of-
# truth invariant (list can never omit a permission) holds.
$permissionLines = ($graphPermissions | ForEach-Object {
    $desc = $graphPermissionDescriptions[$_]
    $label = if ($desc) { "$_ ($desc)" } else { "$_" }
    switch ($graphPermGranted[$_]) {
        'Granted'    { "    - $label" }
        'Unverified' { "    - $label [NOT VERIFIED THIS RUN -- admin consent could not be confirmed against the tenant; if the manual portal step or a previous setup run granted it, it is still in place. To verify or grant manually in Azure Portal: App registrations > $appDisplayName > API permissions > Grant admin consent]" }
        default      { "    - $label [NOT GRANTED -- admin consent failed or was not completed this run; grant manually in Azure Portal: App registrations > $appDisplayName > API permissions > Grant admin consent]" }
    }
}) -join "`n"

# Build the Exchange/Purview RBAC role list the same way -- iterate the $exoRoles single
# source of truth, but render each line from the $exoRoleGranted THREE-state outcome the
# STEP 9 loop recorded (Finding 2, cubic PR #108 round 2): a confirmed grant renders clean;
# a role STEP 9 OBSERVED as failed is marked NOT GRANTED with the exact manual cmdlet; a role
# whose Exchange step was SKIPPED/DECLINED (state never observed) is marked NOT VERIFIED THIS
# RUN -- so a customer who declined Exchange setup on a re-run is never falsely told a long-
# granted role is "NOT GRANTED".
# The role name is captured before the switch: inside a switch clause $_ is the switch's own
# value (the outcome), so '-Role $_' used to print "-Role 'Failed'" instead of the role.
# The manual command starts with the app's Exchange service principal, as the retention hint
# does for Security & Compliance: STEP 9 records a role as Failed when Exchange could not create
# or find it, and New-ManagementRoleAssignment -App fails the same way until it exists.
$exoRoleLines = ($exoRoles | ForEach-Object {
    $exoRoleName = $_
    $desc = $exoRoleDescriptions[$exoRoleName]
    $label = if ($desc) { "$exoRoleName ($desc)" } else { "$exoRoleName" }
    $exoRoleHint = "in an Exchange Online PowerShell (Connect-ExchangeOnline) session -- New-ServicePrincipal -AppId $($app.AppId) -ObjectId $($servicePrincipal.Id) -DisplayName '$appDisplayName' (if absent), then New-ManagementRoleAssignment -Role '$exoRoleName' -App $($app.AppId)"
    switch ($exoRoleGranted[$exoRoleName]) {
        'Granted' { "    - $label" }
        'Failed'  { "    - $label [NOT GRANTED -- grant manually $exoRoleHint]" }
        default   { "    - $label [NOT VERIFIED THIS RUN -- the Exchange configuration step was skipped or could not be verified; if a previous setup run granted this role it is still in place. To verify or grant manually $exoRoleHint]" }
    }
}) -join "`n"

# Retention role line (STEP 9c, Security & Compliance role group). Rendered from the SAME
# three-state $retentionRoleGranted outcome as the EXO roles, but the manual remediation hint
# names the correct S&C sequence (New-ServicePrincipal + New-RoleGroup in a Connect-IPPSSession
# session), NOT the disproved EXO New-ManagementRoleAssignment one-liner.
# Exchange.ManageAsApp consent line, from the same three-state vocabulary as the Graph lines above.
# It used to be printed as granted on every run, even when the step was declined or the consent
# was refused.
$exchangeConsentLine = switch ($exchangeConsentGranted) {
    'Granted'    { "    - Exchange.ManageAsApp API permission" }
    'Unverified' { "    - Exchange.ManageAsApp API permission [NOT VERIFIED THIS RUN -- the Exchange configuration step was skipped or its consent could not be confirmed; if a previous setup run granted it, it is still in place. To verify or grant manually in Azure Portal: App registrations > $appDisplayName > API permissions > Grant admin consent]" }
    default      { "    - Exchange.ManageAsApp API permission [NOT GRANTED -- admin consent failed this run; grant manually in Azure Portal: App registrations > $appDisplayName > API permissions > Grant admin consent]" }
}

$retentionRoleLabel = "$retentionRoleName ($retentionRoleDescription)"
$retentionScHint = "in a Connect-IPPSSession (Security & Compliance) session -- New-ServicePrincipal -AppId $($app.AppId) -ObjectId $($servicePrincipal.Id) -DisplayName '$appDisplayName' (if absent), then New-RoleGroup -Name '$retentionRoleGroupName' -DisplayName '$retentionRoleGroupName' -Roles '$retentionRoleName' -Members <S&C ObjectId from Get-ServicePrincipal>"
$retentionRoleLine = switch ($retentionRoleGranted) {
    'Granted' { "    - $retentionRoleLabel" }
    'Failed'  { "    - $retentionRoleLabel [NOT GRANTED -- grant manually $retentionScHint]" }
    default   { "    - $retentionRoleLabel [NOT VERIFIED THIS RUN -- the Purview retention step was skipped or could not be verified; if a previous setup run granted it, it is still in place. To grant manually $retentionScHint]" }
}

# Fabric / Power BI group line (STEP 9d). Rendered from the SAME three-state $fabricGroupState
# outcome as the EXO/retention roles, following the retention line's switch idiom -- the manual
# remediation for a NOT CREATED group is a directory action, never the Fabric tenant setting
# itself (that step stays manual in every state, see the Fabric section of the template below).
$fabricGroupLine = switch ($fabricGroupState) {
    'Granted'  { "[group present, service principal membership verified]" }
    'Failed'   { "[NOT CONFIGURED -- the group could not be created, or the app's service principal is not a member of it. Check whether the group exists in Entra (Groups > search '$fabricGroupName'); create it only if it is absent, then add the service principal ($($servicePrincipal.Id)) as a member]" }
    'Conflict' { "[NOT CONFIGURED -- a group named '$fabricGroupName' already exists in Entra but is not a usable security group (it is a Microsoft 365 / Unified group, or is not security-enabled). No duplicate was created. Rename, delete or repurpose that group, then re-run the setup script]" }
    default    { "[NOT VERIFIED THIS RUN -- the Fabric admin API group step was skipped or could not be verified; if a previous setup run created it, it is still in place]" }
}

$detailsContent = @"
# ========================================================
# M365 License Optimization Audit - Connection Details
# ========================================================
# Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
# Organization: $orgName
# ========================================================

TENANT INFORMATION:
  Tenant ID:      $($context.TenantId)
  Organization:   $orgName

APP REGISTRATION:
  Application ID: $($app.AppId)
  App Name:       $appDisplayName
  Object ID:      $($app.Id)

CERTIFICATE:
  Thumbprint:     $($cert.Thumbprint)
  Valid From:      $($certStartDate.ToString('yyyy-MM-dd'))
  Valid Until:     $($certEndDate.ToString('yyyy-MM-dd'))
  PFX File:       M365-LOA-Audit-Cert.pfx
  Note: The signing certificate's private key remains installed in this
        machine's CurrentUser\My certificate store (thumbprint above) so the
        audit can be re-run; remove it manually at engagement close if
        desired.

PERMISSIONS GRANTED:
  Microsoft Graph API:
$permissionLines

  Exchange Online:
$exchangeConsentLine
$exoRoleLines

  Microsoft Purview (Security & Compliance role group '$retentionRoleGroupName'):
$retentionRoleLine

  Fabric / Power BI read-only admin APIs (MANUAL -- Fabric administrator):
    Security group '$fabricGroupName' $fabricGroupLine
    1. Open https://app.fabric.microsoft.com/admin-portal/tenantSettings
    2. Admin API settings > "Service principals can access read-only admin APIs" > Enabled
    3. Apply to: Specific security groups > add '$fabricGroupName'
    4. Apply, then wait up to 15 minutes before the auditor re-runs.
    Without this setting the audit still runs; Power BI Pro right-sizing stays SKU-only
    (overlap / Premium Per User). Activity-based author vs viewer detection is skipped.
    Do NOT add Power BI application permissions to the app registration -- they break
    service-principal access to these APIs (HTTP 401).

  Azure AD Role:
    - Security Reader

  ALL PERMISSIONS ARE READ-ONLY except ReportSettings.ReadWrite.All.
  ReportSettings.ReadWrite.All is used ONLY to unhide anonymized user data
  in usage reports (default behavior). After the
  audit completes, the customer must re-enable privacy in M365 Admin
  Center > Settings > Org settings > Reports > "Display concealed user,
  group, and site names in all reports".

CUSTOMER CONTACT:
  Name:  [TO BE FILLED IN]
  Email: [TO BE FILLED IN]
  Phone: [TO BE FILLED IN]

AUDIT DATES:
  Start: [TO BE FILLED IN]
  End:   [TO BE FILLED IN]
"@

$detailsContent | Out-File -FilePath "$packageDir\App-Registration-Details.txt" -Encoding UTF8

Write-Host "  + Auditor package created at: $packageDir" -ForegroundColor Green
Write-Host "`n  Package contents:" -ForegroundColor White
Get-ChildItem $packageDir | ForEach-Object { Write-Host "    * $($_.Name)" -ForegroundColor Gray }

# ========================================================
# SUMMARY
# ========================================================
# The closing banner is driven by the SAME grant outcomes App-Registration-Details.txt renders
# in STEP 11, so for every state a step records the console and the file agree:
# $graphPermGranted (STEP 8, reconciled against the tenant in STEP 8b), $exchangeConsentGranted and
# $exoRoleGranted (STEP 9), $retentionRoleGranted (STEP 9c) and $fabricGroupState (STEP 9d). An
# item that is not Granted
# is either 'Unverified' -- its state was never observed this run (the step was skipped or
# declined, or its verification read failed) -- and listed under "please confirm", never worded
# as a failure; or anything else ('Failed', 'Conflict', or a value this block does not know),
# and listed as failed. The unknown case fails closed, so a refusal is never shown as a notice;
# no step records such a value, and if one ever did, the file's Exchange, Purview and Fabric
# lines would say NOT VERIFIED where this banner escalates.
# $consentFailed is deliberately not read: it is STEP 8's count from BEFORE the STEP 8b
# reconciliation, so a grant the tenant confirmed after a replication-lag failure still counts
# there and the banner would contradict the details file. STEP 10 (Security Reader) is left out
# on purpose -- see the DR-022b note above STEP 10. The console names the items only; each
# item's line, with its manual step where it has one, stays in App-Registration-Details.txt.
$setupFailedItems     = [System.Collections.Generic.List[string]]::new()
$setupUnverifiedItems = [System.Collections.Generic.List[string]]::new()
$setupOutcomeAreas = @(
    @{ Label = 'Microsoft Graph permissions'; Names = $graphPermissions;     States = $graphPermGranted }
    @{ Label = 'Exchange Online API permission'; Names = @('Exchange.ManageAsApp'); States = @{ 'Exchange.ManageAsApp' = $exchangeConsentGranted } }
    @{ Label = 'Exchange Online roles';       Names = $exoRoles;             States = $exoRoleGranted }
    @{ Label = 'Purview retention role';      Names = @($retentionRoleName); States = @{ $retentionRoleName = $retentionRoleGranted } }
    @{ Label = 'Fabric admin API group';      Names = @($fabricGroupName);   States = @{ $fabricGroupName = $fabricGroupState } }
)
foreach ($outcomeArea in $setupOutcomeAreas) {
    $areaFailed     = @($outcomeArea.Names | Where-Object { $outcomeArea.States[$_] -ne 'Granted' -and $outcomeArea.States[$_] -ne 'Unverified' })
    $areaUnverified = @($outcomeArea.Names | Where-Object { $outcomeArea.States[$_] -eq 'Unverified' })
    if ($areaFailed.Count -gt 0)     { $setupFailedItems.Add("$($outcomeArea.Label): $($areaFailed -join ', ')") }
    if ($areaUnverified.Count -gt 0) { $setupUnverifiedItems.Add("$($outcomeArea.Label): $($areaUnverified -join ', ')") }
}

Write-Host "`n============================================================" -ForegroundColor Cyan
if ($setupFailedItems.Count -gt 0) {
    Write-Host "  SETUP COMPLETE -- WITH WARNINGS, action required" -ForegroundColor Yellow
} elseif ($setupUnverifiedItems.Count -gt 0) {
    Write-Host "  SETUP COMPLETE -- PLEASE CONFIRM" -ForegroundColor Cyan
} else {
    Write-Host "  SETUP COMPLETE!" -ForegroundColor Green
}
Write-Host "============================================================" -ForegroundColor Cyan

if ($setupFailedItems.Count -gt 0) {
    Write-Host "`n  Failed -- action required:" -ForegroundColor Yellow
    foreach ($outcomeItem in $setupFailedItems) { Write-Host "    - $outcomeItem" -ForegroundColor Yellow }
}
if ($setupUnverifiedItems.Count -gt 0) {
    Write-Host "`n  Not verified this run -- please confirm:" -ForegroundColor White
    foreach ($outcomeItem in $setupUnverifiedItems) { Write-Host "    - $outcomeItem" -ForegroundColor White }
    Write-Host "    If a previous setup run or a manual step put these in place, they still are." -ForegroundColor Gray
}
if ($setupFailedItems.Count -gt 0 -or $setupUnverifiedItems.Count -gt 0) {
    Write-Host "  See App-Registration-Details.txt for each item." -ForegroundColor Gray
}

Write-Host "`n  App Registration: $appDisplayName" -ForegroundColor White
Write-Host "  Application ID:   $($app.AppId)" -ForegroundColor White
Write-Host "  Tenant ID:        $($context.TenantId)" -ForegroundColor White
Write-Host "  Certificate:      Valid until $($certEndDate.ToString('MMMM dd, yyyy'))" -ForegroundColor White

Write-Host "`n  NEXT STEPS:" -ForegroundColor Yellow
Write-Host "  1. Open App-Registration-Details.txt and fill in contact info" -ForegroundColor White
Write-Host "  2. ZIP the M365-LOA-Audit-Package folder" -ForegroundColor White
Write-Host "  3. Send the ZIP to your auditor via secure channel" -ForegroundColor White
Write-Host "  4. Share the certificate password SEPARATELY (phone/SMS/Teams)" -ForegroundColor White
Write-Host "  5. As a Fabric administrator, complete the manual Fabric admin API tenant setting in App-Registration-Details.txt" -ForegroundColor White

Write-Host "`n  SECURITY REMINDERS:" -ForegroundColor Yellow
Write-Host "  - All access is READ-ONLY" -ForegroundColor Gray
Write-Host "  - Certificate expires in 3 months" -ForegroundColor Gray
Write-Host "  - To revoke: Azure Portal > App Registrations > $appDisplayName > Delete" -ForegroundColor Gray
Write-Host "  - All auditor access is logged in Azure AD sign-in logs" -ForegroundColor Gray

Write-Host "`n============================================================`n" -ForegroundColor Cyan
Stop-SetupLog
