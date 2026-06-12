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

function Get-PackageEffortHours {
    <#
    .SYNOPSIS
        hours = ceil-to-half-hour((EffortBaseMin + EffortPerUserMin * users + overhead) / 60).
        Deliberately coarse -- scoping-grade estimates; the proposal's methodology
        footnote says so explicitly.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ActionDef,
        [Parameter(Mandatory)][int]$UserCount,
        [ValidateRange(0, [int]::MaxValue)][int]$ConfirmationOverheadMin = 0
    )
    $minutes = [double]$ActionDef.EffortBaseMin + ([double]$ActionDef.EffortPerUserMin * $UserCount) + $ConfirmationOverheadMin
    return [decimal]([math]::Ceiling($minutes / 30) * 0.5)
}

function Get-PaybackBand {
    <#
    .SYNOPSIS
        Payback band from INTERNAL effort cost vs annual savings. The euro effort figure
        is never returned or rendered -- only the band (option C decision in the spec).
        green < 1 month, gold < 1 quarter, grey < 1 year, none otherwise or zero savings.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][decimal]$EffortHours,
        [Parameter(Mandatory)][decimal]$HourlyRateEUR,
        [Parameter(Mandatory)][AllowNull()][decimal]$AnnualSavingsEUR
    )
    if ($AnnualSavingsEUR -le 0) { return 'none' }
    $months = ($EffortHours * $HourlyRateEUR) / ($AnnualSavingsEUR / 12)
    if ($months -lt 1) { return 'green' }
    if ($months -lt 3) { return 'gold' }
    if ($months -lt 12) { return 'grey' }
    return 'none'
}

Export-ModuleMember -Function @(
    'ConvertTo-RemDecimal',
    'Import-RemediationActions',
    'Get-EngagementConfig',
    'Get-PackageEffortHours',
    'Get-PaybackBand'
)
