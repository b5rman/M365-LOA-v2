Set-StrictMode -Version Latest

# -- Dependency guard (ExcelWriter PR #95 precedent): TargetLicense needs Get-SkuMonthlyPrice /
# Get-ComplianceNettingAddon / Get-TenantFamilyInfo from Helpers.psm1. The orchestrator imports
# Helpers before this module, but a standalone post-processor (M365-RemediationPlan.ps1 /
# M365-RemediationDoc.ps1) may import the engine chain alone -- without this guard the Helpers
# call sites would throw CommandNotFound. Deliberately NOT -Force (would reset Helpers'
# script-scope logging state) and NOT -Global (nested visibility is sufficient).
if (-not (Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue)) {
    Import-Module "$PSScriptRoot\Helpers.psm1" -DisableNameChecking
}

# Section-3.4 locked copy (ASCII: '--' for dashes, 'EUR' currency word, no smart quotes).
# Defined ONCE here; Get-TargetLicenseAggregate (T2b) references this constant, never redeclares it.
$script:TargetLicenseDisclaimer = 'Base-license view only. Figures on this tab are the cost of each user''s primary base suite (or base Exchange), not the full license stack. Do not add these totals to the plan''s Optimization Potential -- that total already includes add-on reclaims, account removals, pool waste, and many of the same base moves under Committed. Committed = base moves this plan already packages; Additional = usage-based base candidates not yet in a package (review before acting).'

# Resolves a held partnumber to its canonical base via SkuData.PlanCapabilityAliases
# (e.g. MICROSOFT365_E3 -> SPE_E3, Office_365_E3_(no_Teams) -> ENTERPRISEPACK), so every
# EEA / no-Teams / HUB / COMM spelling collapses onto the base this module reasons about.
# Same defensive ContainsKey idiom as Helpers' Get-TenantFamilyInfo: an absent SkuData or
# alias map returns the held partnumber unchanged rather than throwing.
function Resolve-SkuCanonical {
    param([string]$Held, $SkuData)
    if ($null -ne $SkuData -and $SkuData.ContainsKey('PlanCapabilityAliases') -and
        $SkuData.PlanCapabilityAliases.ContainsKey($Held)) {
        return [string]$SkuData.PlanCapabilityAliases[$Held]
    }
    return $Held
}

Export-ModuleMember -Function @()
