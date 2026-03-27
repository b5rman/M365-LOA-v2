# Connection.psm1 - Auth & Connection (Section 4)
# FROZEN: Verbatim copy from M365-LOA.ps1 lines 900-1097. DO NOT MODIFY.

function Connect-LOA {
    <#
    .SYNOPSIS
        Handles all module validation, Graph + EXO connection, and privacy settings.
        Returns a hashtable with connection state.
    .PARAMETER Params
        Hashtable of script parameters passed from the orchestrator.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Params
    )

    # Unpack parameters
    $SkipEXO               = $Params.SkipEXO
    $NoExcel               = $Params.NoExcel
    $AutoInstallModules    = $Params.AutoInstallModules
    $KeepHashedUPNs        = $Params.KeepHashedUPNs
    $ClientId              = $Params.ClientId
    $TenantId              = $Params.TenantId
    $CertificateThumbprint = $Params.CertificateThumbprint
    $CertificatePath       = $Params.CertificatePath
    $CertificatePassword   = $Params.CertificatePassword
    $_scriptRoot           = $Params.ScriptRoot

    Write-Log "Script started - PowerShell $($PSVersionTable.PSVersion), OS: $([System.Environment]::OSVersion.VersionString)"

    $requiredModules = @(
        "Microsoft.Graph.Authentication",
        "Microsoft.Graph.Users",
        "Microsoft.Graph.Reports",
        "Microsoft.Graph.Identity.DirectoryManagement"
    )

    $missingRequired = @($requiredModules | Where-Object { -not (Get-Module -ListAvailable -Name $_) })
    if ($missingRequired.Count -gt 0) {
        if ($AutoInstallModules) {
            foreach ($mod in $missingRequired) {
                Write-Host "  Installing module $mod ..." -ForegroundColor Yellow
                Install-Module -Name $mod -Scope CurrentUser -Force -AllowClobber
            }
        } else {
            Write-Host "`nMissing required modules:" -ForegroundColor Red
            foreach ($mod in $missingRequired) {
                Write-Host "    Install-Module $mod -Scope CurrentUser" -ForegroundColor Yellow
            }
            Write-Host "`nInstall the modules above, or re-run with -AutoInstallModules to install automatically.`n" -ForegroundColor Red
            throw "Missing required modules: $($missingRequired -join ', '). Use -AutoInstallModules to install automatically."
        }
    }
    foreach ($mod in $requiredModules) {
        Import-Module $mod -ErrorAction Stop
    }

    $exoAvailable = $false
    if ($SkipEXO) {
        Write-Host "  -SkipEXO specified - Exchange Online connection will be skipped." -ForegroundColor Yellow
        Write-Host "  Mailbox type, litigation hold, and MDO policy coverage will NOT be available." -ForegroundColor Yellow
    } elseif (Get-Module -ListAvailable -Name ExchangeOnlineManagement) {
        Import-Module ExchangeOnlineManagement -ErrorAction SilentlyContinue
        $exoAvailable = $true
    } else {
        Write-Host "  ExchangeOnlineManagement module not found - mailbox type detection will be skipped." -ForegroundColor Yellow
        Write-Host "  Install with: Install-Module ExchangeOnlineManagement -Scope CurrentUser" -ForegroundColor Yellow
    }

    $importExcelAvailable = $false
    if (-not $NoExcel) {
        if (Get-Module -ListAvailable -Name ImportExcel) {
            Import-Module ImportExcel -ErrorAction SilentlyContinue
            $importExcelAvailable = $true
        } else {
            Write-Host "  ImportExcel module not found - Excel output will be skipped (CSVs still produced)." -ForegroundColor Yellow
            Write-Host "  Install with: Install-Module ImportExcel -Scope CurrentUser" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  Excel output disabled via -NoExcel switch." -ForegroundColor DarkGray
    }

    # ── Auto-detect LOA-Connection.json ──
    if (-not $ClientId -and -not $TenantId -and -not $CertificateThumbprint -and -not $CertificatePath) {
        $configPaths = @(
            (Join-Path $_scriptRoot "LOA-Connection.json"),
            (Join-Path (Get-Location).Path "LOA-Connection.json"),
            (Join-Path $_scriptRoot "M365-LOA-Audit-Package" "LOA-Connection.json"),
            (Join-Path (Get-Location).Path "M365-LOA-Audit-Package" "LOA-Connection.json")
        )
        foreach ($cfgPath in $configPaths) {
            if (Test-Path $cfgPath) {
                try {
                    $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
                    $ClientId              = $cfg.ClientId
                    $TenantId              = $cfg.TenantId
                    $CertificateThumbprint = $cfg.CertificateThumbprint
                    Write-Host "  Auto-detected connection config: $cfgPath" -ForegroundColor Green
                    Write-Host "    Tenant: $TenantId  App: $ClientId" -ForegroundColor Gray
                    break
                } catch {
                    Write-Warning "  LOA-Connection.json found at $cfgPath but failed to parse: $($_.Exception.Message)"
                    Write-Warning "  Falling back to interactive login."
                }
            }
        }
    }

    # ── Validate certificate-auth ──
    $useCertAuth = $false
    if ($ClientId -or $TenantId -or $CertificateThumbprint -or $CertificatePath) {
        if (-not $ClientId -or -not $TenantId) {
            throw "Certificate-based auth requires both -ClientId and -TenantId."
        }
        if (-not $CertificateThumbprint -and -not $CertificatePath) {
            throw "Certificate-based auth requires either -CertificateThumbprint or -CertificatePath."
        }
        $useCertAuth = $true

        if ($CertificatePath) {
            if (-not $CertificatePassword) {
                $CertificatePassword = Read-Host -Prompt "Enter certificate password" -AsSecureString
            }
            $importedCert = Import-PfxCertificate -FilePath $CertificatePath `
                -CertStoreLocation Cert:\CurrentUser\My -Password $CertificatePassword -ErrorAction Stop
            $CertificateThumbprint = $importedCert.Thumbprint
            Write-Host "  Certificate imported (thumbprint: $CertificateThumbprint)" -ForegroundColor Green
        }
    }

    Write-Host "`n[1/12] Connecting to Microsoft Graph ..." -ForegroundColor Cyan
    Write-Log "[1/12] Connecting to Microsoft Graph"

    if ($useCertAuth) {
        Connect-MgGraph -ClientId $ClientId -TenantId $TenantId `
                        -CertificateThumbprint $CertificateThumbprint -NoWelcome
        $ctx = Get-MgContext
        Write-Host "  Connected via certificate auth  App: $ClientId  Tenant: $($ctx.TenantId)" -ForegroundColor Green
    } else {
        $scopes = @("User.Read.All", "Reports.Read.All", "AuditLog.Read.All", "Policy.Read.All", "RoleManagement.Read.Directory", "Group.Read.All", "DeviceManagementManagedDevices.Read.All", "CloudLicensing.Read.All")
        $scopes += "Organization.Read.All"
        if (-not $KeepHashedUPNs) { $scopes += "ReportSettings.ReadWrite.All" }
        Connect-MgGraph -Scopes $scopes -NoWelcome
        $ctx = Get-MgContext
        Write-Host "  Connected as: $($ctx.Account)  Tenant: $($ctx.TenantId)" -ForegroundColor Green
    }

    $tenantDisplayName = ""
    try {
        $tenantDisplayName = (Get-MgOrganization).DisplayName
        if ($tenantDisplayName) { Write-Log "Tenant display name: $tenantDisplayName" }
    } catch {
        Write-Log "Could not fetch tenant display name: $($_.Exception.Message)" -Level WARN
    }

    $exoConnected = $false
    if ($exoAvailable) {
        Write-Host "  Connecting to Exchange Online ..." -ForegroundColor Cyan
        try {
            if ($useCertAuth) {
                $orgDomain = @((Get-MgOrganization).VerifiedDomains) | Where-Object { $_.IsInitial -eq $true } | Select-Object -First 1 -ExpandProperty Name
                if (-not $orgDomain) { throw "Could not determine initial domain for EXO certificate auth." }
                Connect-ExchangeOnline -AppId $ClientId -CertificateThumbprint $CertificateThumbprint `
                                       -Organization $orgDomain -ShowBanner:$false
            } else {
                Connect-ExchangeOnline -ShowBanner:$false
            }
            $exoConnected = $true
            Write-Host "  Exchange Online connected." -ForegroundColor Green
        } catch {
            Write-Log "Exchange Online connection failed" -Level ERROR -ErrorRecord $_
            Write-Warning "  Could not connect to Exchange Online: $($_.Exception.Message)"
            Write-Warning "  Mailbox type detection will be skipped."
            if ($useCertAuth) {
                Write-Warning "  TIP: Ensure Exchange.ManageAsApp is consented and RBAC roles are assigned."
            } else {
                Write-Warning "  TIP: Run 'Update-Module ExchangeOnlineManagement -Force' then retry."
            }
        }
    }

    # ── Unhide user data in reports ──
    $privacyChanged = $false
    if (-not $KeepHashedUPNs) {
        Write-Host "`n[*] Checking report privacy setting ..." -ForegroundColor Yellow
        try {
            $settings = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings"
            if ($settings['displayConcealedNames'] -eq $true) {
                if ($PSCmdlet.ShouldProcess("Tenant report privacy setting", "Set displayConcealedNames to false")) {
                    Write-Host "  Unhiding user data in reports ..." -ForegroundColor Yellow
                    $body = @{ displayConcealedNames = $false } | ConvertTo-Json
                    Invoke-MgGraphRequest -Method PATCH -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings" `
                        -Body $body -ContentType "application/json"
                    $privacyChanged = $true
                    Start-Sleep -Seconds 5
                } else {
                    Write-Host "  Skipped - privacy setting not changed (user declined or -WhatIf)." -ForegroundColor DarkGray
                }
            } else {
                Write-Host "  User data already visible." -ForegroundColor Green
            }
        } catch {
            Write-Log "Could not update privacy setting" -Level ERROR -ErrorRecord $_
            Write-Warning "Could not update privacy setting: $($_.Exception.Message)"
        }
    }

    return @{
        ExoConnected        = $exoConnected
        ExoAvailable        = $exoAvailable
        ImportExcelAvailable = $importExcelAvailable
        UseCertAuth         = $useCertAuth
        PrivacyChanged      = $privacyChanged
        TenantDisplayName   = $tenantDisplayName
        ClientId            = $ClientId
        TenantId            = $TenantId
        CertificateThumbprint = $CertificateThumbprint
    }
}

Export-ModuleMember -Function Connect-LOA
