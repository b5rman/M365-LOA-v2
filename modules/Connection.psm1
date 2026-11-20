# Connection.psm1 - Auth & Connection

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
            Write-Host "`nInstall the modules above and run again.`n" -ForegroundColor Red
            $installCommands = ($missingRequired | ForEach-Object { "Install-Module $_ -Scope CurrentUser" }) -join '; '
            throw "Missing required modules: $($missingRequired -join ', '). Install them ($installCommands) and run again."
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
        # ExchangeOnlineManagement 3.9.x has a regression where Connect-IPPSSession
        # with cert auth throws NullReferenceException. Prefer the highest installed
        # version <= 3.8.x; fall back to whatever is available with a warning.
        $exoVersions = @(Get-Module -ListAvailable -Name ExchangeOnlineManagement |
            Sort-Object Version -Descending)
        $preferred = $exoVersions | Where-Object { $_.Version.Major -lt 3 -or ($_.Version.Major -eq 3 -and $_.Version.Minor -lt 9) } | Select-Object -First 1
        if ($preferred) {
            Import-Module $preferred.Path -ErrorAction SilentlyContinue
        } else {
            Import-Module ExchangeOnlineManagement -ErrorAction SilentlyContinue
            Write-Host "  ! ExchangeOnlineManagement $($exoVersions[0].Version) detected -- 3.9.x has a known Connect-IPPSSession regression that may break compliance posture." -ForegroundColor Yellow
            Write-Host "    Pin to 3.7.2: Install-Module ExchangeOnlineManagement -RequiredVersion 3.7.2 -Force -Scope CurrentUser" -ForegroundColor Yellow
        }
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
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Excel output disabled via -NoExcel switch."
        } else {
            Write-Host "  Excel output disabled via -NoExcel switch." -ForegroundColor DarkGray
        }
    }

    # ── Auto-detect LOA-Connection.json ──
    if (-not $ClientId -and -not $TenantId -and -not $CertificateThumbprint -and -not $CertificatePath) {
        $configPaths = @(
            (Join-Path $_scriptRoot "LOA-Connection.json"),
            (Join-Path (Get-Location).Path "LOA-Connection.json"),
            (Join-Path (Join-Path $_scriptRoot "M365-LOA-Audit-Package") "LOA-Connection.json"),
            (Join-Path (Join-Path (Get-Location).Path "M365-LOA-Audit-Package") "LOA-Connection.json")
        )
        foreach ($cfgPath in $configPaths) {
            if (Test-Path $cfgPath) {
                try {
                    $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
                    $ClientId              = $cfg.ClientId
                    $TenantId              = $cfg.TenantId
                    $CertificateThumbprint = $cfg.CertificateThumbprint
                    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                        Write-Verbose -Message "  Auto-detected connection config: $cfgPath"
                        Write-Verbose -Message "    Tenant: $TenantId  App: $ClientId"
                    } else {
                        Write-Host "  Auto-detected connection config: $cfgPath" -ForegroundColor Green
                        Write-Host "    Tenant: $TenantId  App: $ClientId" -ForegroundColor Gray
                    }
                    break
                } catch {
                    throw "LOA-Connection.json found at '$cfgPath' but could not be parsed: $($_.Exception.Message)"
                }
            }
        }
    }

    if (-not $ClientId -or -not $TenantId -or (-not $CertificateThumbprint -and -not $CertificatePath)) {
        throw "LOA-Connection.json not found or incomplete. Place the file from the customer's audit package next to Invoke-M365LOA.ps1. Interactive login is not permitted."
    }

    # ── Import PFX if path provided instead of thumbprint ──
    if ($CertificatePath) {
        if (-not $CertificatePassword) {
            $CertificatePassword = Read-Host -Prompt "Enter certificate password" -AsSecureString
        }
        $importedCert = Import-PfxCertificate -FilePath $CertificatePath `
            -CertStoreLocation Cert:\CurrentUser\My -Password $CertificatePassword -ErrorAction Stop
        $CertificateThumbprint = $importedCert.Thumbprint
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Certificate imported (thumbprint: $CertificateThumbprint)"
        } else {
            Write-Host "  Certificate imported (thumbprint: $CertificateThumbprint)" -ForegroundColor Green
        }
    }

    Write-Host "`n[1/12] Connecting to Microsoft Graph ..." -ForegroundColor Cyan
    Write-Log "[1/12] Connecting to Microsoft Graph"

    Connect-MgGraph -ClientId $ClientId -TenantId $TenantId `
                    -CertificateThumbprint $CertificateThumbprint -NoWelcome
    $ctx = Get-MgContext
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Connected via certificate auth  App: $ClientId  Tenant: $($ctx.TenantId)"
    } else {
        Write-Host "  Connected via certificate auth  App: $ClientId  Tenant: $($ctx.TenantId)" -ForegroundColor Green
    }

    $tenantDisplayName = ""
    try {
        $tenantDisplayName = (Get-MgOrganization).DisplayName
        if ($tenantDisplayName) { Write-Log "Tenant display name: $tenantDisplayName" }
    } catch {
        Write-Log "Could not fetch tenant display name: $($_.Exception.Message)" -Level WARN
    }

    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        if ($tenantDisplayName) {
            Write-Host "  Connected tenant: $tenantDisplayName ($($ctx.TenantId))" -ForegroundColor Green
        } else {
            Write-Host "  Connected tenant ID: $($ctx.TenantId)" -ForegroundColor Green
        }
    }

    $exoConnected = $false
    if ($exoAvailable) {
        Write-Host "  Connecting to Exchange Online ..." -ForegroundColor Cyan
        try {
            $orgDomain = @((Get-MgOrganization).VerifiedDomains) | Where-Object { $_.IsInitial -eq $true } | Select-Object -First 1 -ExpandProperty Name
            if (-not $orgDomain) { throw "Could not determine initial domain for EXO certificate auth." }
            Connect-ExchangeOnline -AppId $ClientId -CertificateThumbprint $CertificateThumbprint `
                                   -Organization $orgDomain -ShowBanner:$false
            $exoConnected = $true
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  Exchange Online connected."
            } else {
                Write-Host "  Exchange Online connected." -ForegroundColor Green
            }
        } catch {
            Write-Log "Exchange Online connection failed" -Level ERROR -ErrorRecord $_
            Write-Warning "  Could not connect to Exchange Online: $($_.Exception.Message)"
            Write-Warning "  Mailbox type detection will be skipped."
            Write-Warning "  TIP: Ensure Exchange.ManageAsApp is consented and RBAC roles are assigned."
        }
    }

    # ── Unhide user data in reports ──
    $privacyChanged = $false
    if (-not $KeepHashedUPNs) {
        Write-Host "`n[*] Checking report privacy setting ..." -ForegroundColor Yellow
        try {
            $settings = Invoke-GraphWithRetry -Method GET -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings"
            if ($settings['displayConcealedNames'] -eq $true) {
                if ($PSCmdlet.ShouldProcess("Tenant report privacy setting", "Set displayConcealedNames to false")) {
                    Write-Host "  Unhiding user data in reports ..." -ForegroundColor Yellow
                    $body = @{ displayConcealedNames = $false } | ConvertTo-Json
                    # A successful SDK PATCH can emit a null pipeline item; only our connection state returns.
                    [void](Invoke-GraphWithRetry -Method PATCH -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings" `
                        -Body $body -ContentType "application/json"
                    )
                    $privacyChanged = $true
                    Start-Sleep -Seconds 5
                } else {
                    Write-Host "  Skipped - privacy setting not changed (user declined or -WhatIf)." -ForegroundColor DarkGray
                }
            } else {
                if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                    Write-Verbose -Message "  User data already visible."
                } else {
                    Write-Host "  User data already visible." -ForegroundColor Green
                }
            }
        } catch {
            Write-Log "Could not update privacy setting" -Level ERROR -ErrorRecord $_
            Write-Warning "Could not update privacy setting: $($_.Exception.Message)"
        }
    }

    return @{
        ExoConnected          = $exoConnected
        ExoAvailable          = $exoAvailable
        ImportExcelAvailable  = $importExcelAvailable
        PrivacyChanged        = $privacyChanged
        TenantDisplayName     = $tenantDisplayName
        ClientId              = $ClientId
        TenantId              = $TenantId
        CertificateThumbprint = $CertificateThumbprint
    }
}

function Restore-LOAPrivacySetting {
    <#
    .SYNOPSIS
        Restores the tenant report privacy setting (displayConcealedNames = true)
        that Connect-LOA lowered for the run. GDPR-relevant: the unhidden state
        must not outlive the audit. Best-effort -- on failure a prominent warning
        tells the operator to restore manually.
    #>
    [CmdletBinding()]
    param()
    try {
        Write-Host "`n[*] Restoring report privacy setting (displayConcealedNames = true) ..." -ForegroundColor Yellow
        $body = @{ displayConcealedNames = $true } | ConvertTo-Json
        # A successful SDK PATCH can emit a null pipeline item; only the Boolean returns.
        [void](Invoke-GraphWithRetry -Method PATCH -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings" `
            -Body $body -ContentType "application/json"
        )
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Report privacy setting restored."
        } else {
            Write-Host "  Report privacy setting restored." -ForegroundColor Green
        }
        Write-Log "Report privacy setting restored (displayConcealedNames = true)"
        return $true
    } catch {
        Write-Log "Failed to restore report privacy setting" -Level ERROR -ErrorRecord $_
        Write-Warning "Could not restore the tenant report privacy setting (displayConcealedNames). User names remain VISIBLE in usage reports -- restore manually: M365 admin center > Settings > Org settings > Reports, or PATCH /v1.0/admin/reportSettings with {displayConcealedNames:true}."
        return $false
    }
}

Export-ModuleMember -Function Connect-LOA, Restore-LOAPrivacySetting
