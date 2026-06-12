# RemediationEngine.psm1 - Pure transform: audit CSV rows -> phased remediation plan object.
# Consumed by M365-RemediationPlan.ps1 (HTML) and M365-RemediationDoc.ps1 (docx) -- Plan 2/3.
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md

function ConvertTo-RemDecimal {
    # KEEP IN SYNC with Parse-Decimal in M365-Heatmap.ps1 -- same locale-robust contract:
    # Input is a string CSV cell (not a typed [decimal]).
    # European (1.234,56 / 114,96 / -114,96): comma decimal separator, optional dot thousands,
    #   accepts 1-2 decimal digits (\d{1,2}), leading minus preserved by the s2 transform.
    # US (1,234.56), plain (114.96), empty -> 0, never throws.
    param([string]$s)
    $s = ("$s" -replace "[$([char]0x20AC) ]", '').Trim()
    if (-not $s) { return [decimal]0 }
    $v = [decimal]0
    if ($s -match '^-?[\d.]+,\d{1,2}$') {
        $s2 = $s -replace '\.', '' -replace ',', '.'
        if ([decimal]::TryParse($s2, [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    }
    $s = $s -replace ',', ''
    if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return [decimal]0
}

function Import-RemediationActions {
    <#
    .SYNOPSIS
        Loads remediation/RemediationActions.json into hashtable-addressable form:
        @{ Settings = <psobject>; Actions = @{ TAG -> action definition } }.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "RemediationActions file not found: $Path"
    }
    $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $actions = @{}
    foreach ($p in $raw.Actions.PSObject.Properties) { $actions[$p.Name] = $p.Value }
    return @{ Settings = $raw.Settings; Actions = $actions }
}

function Get-EngagementConfig {
    <#
    .SYNOPSIS
        Loads the OPTIONAL, GITIGNORED LOA-Engagement.json. The hourly rate is internal
        only -- it feeds payback banding and is never rendered in any deliverable.
        Missing or malformed config falls back to the default and never blocks a run.
    #>
    [CmdletBinding()]
    param([string]$ScriptRoot = $PSScriptRoot)
    $cfg = @{ HourlyRateEUR = [decimal]125 }
    $path = Join-Path $ScriptRoot 'LOA-Engagement.json'
    if (Test-Path -LiteralPath $path) {
        try {
            $j = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            if ($j.PSObject.Properties['HourlyRateEUR'] -and [decimal]$j.HourlyRateEUR -gt 0) {
                $cfg.HourlyRateEUR = [decimal]$j.HourlyRateEUR
            }
        } catch {
            Write-Warning "LOA-Engagement.json unreadable -- using default rate. $($_.Exception.Message)"
        }
    }
    return $cfg
}

Export-ModuleMember -Function @(
    'ConvertTo-RemDecimal',
    'Import-RemediationActions',
    'Get-EngagementConfig'
)
