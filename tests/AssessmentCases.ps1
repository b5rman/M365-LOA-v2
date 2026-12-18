using module ../modules/Classes.psm1

# Synthetic cases from the December 2026 wording reviews. Dot-source from BeforeAll.
# Keep the fixture independent of Pester so the exact same inputs run in the baseline process.
function Get-AssessmentCase {
    $shapes = @(
        'nonGuestActive','nonGuestActiveCaWideMdo','nonGuestDormant','nonGuestDormantAdmin',
        'nonGuestDormantAdminHold','nonGuestDormantDirSyncRecv','nonGuestEmailEntitled',
        'nonGuestEmailOnly','nonGuestEmailOnlyHold','nonGuestEmailOnlyOd50g','nonGuestNoAct',
        'nonGuestNoActBigMbx','nonGuestOdSync','nonGuestF1Fit','nonGuestSharedMbxHold',
        'nonGuestSharedMbxIdleMdo','disabledPlain','disabledHold','disabledSharedMdo',
        'gDormantCa','gMbxCaMdo','gMbxHold','exMeasuredWeb','exMeasuredArchiveWebCaMdo',
        'exMeasuredLegacy','exForwardWeb','nonGuestNever','nonGuestLowTeams','roomHold',
        'nonGuestActivePbiNoEvents'
    )
    $stacks = @(
        'SPE_E3','SPE_E5','ENTERPRISEPACK','SPB','O365_BUSINESS_PREMIUM','SPE_F1',
        'EXCHANGESTANDARD','SPE_E3+MCOEV','SPE_E5+POWER_BI_PRO','SPE_E3+Microsoft_365_Copilot'
    )
    foreach ($shape in $shapes) {
        foreach ($stack in $stacks) {
            @{ CaseId = "$shape/$stack"; Shape = $shape; Stack = $stack; Override = @{} }
        }
    }

    $focus = @(
        @{ MailboxSizeMB = 6500; CaPolicies = 'Policy A; Policy B; Policy C; Policy D; Policy E; Policy F'; MatchedScopedCaPolicy = $true }
        @{ LicenseErrors = 'POWER_BI_PRO: CountViolation' }
        # Audit finding 33: 281 writes its card for a PROVEN removable direct assignment, so the focus seat carries the proven subset beside the descriptive overlap.
        @{ HasOverlap = $true; OverlappingSkus = 'Microsoft 365 F3'; LicenseGroups = 'Example group'; RemovableDirectPartNums = [System.Collections.Generic.List[string]]@('SPE_F1'); RemovableDirectSkus = 'Microsoft 365 F3'; RemovableDirectGroupsBySku = @{ SPE_F1 = [string[]]@('Example group') } }
        @{ IsLicensed = $false; MailboxSizeMB = 0; MailboxType = ''; CaPolicies = 'Policy A; Policy B; Policy C'; MatchedScopedCaPolicy = $false }
        @{ IsLicensed = $false; LastSignIn = ''; DaysSinceSignIn = $null; MailboxSizeMB = 44; ODFileCount = 2; MailboxType = ''; MailboxLocation = 'Unknown' }
        @{ IsLicensed = $false; MailboxSizeMB = 44; IsLitigationHold = $true }
    )
    for ($i = 0; $i -lt $focus.Count; $i++) {
        $stack = if ($i -eq 0) { 'EXCHANGESTANDARD' } else { 'SPE_F1' }
        @{ CaseId = 'Focus{0:D2}' -f ($i+1); Shape = 'nonGuestActive'; Stack = $stack; Override = $focus[$i] }
    }
}

function Copy-AssessmentValue($Value) {
    if ($Value -is [hashtable]) {
        $copy = $Value.Clone()
        foreach ($key in $Value.Keys) { $copy[$key] = Copy-AssessmentValue $Value[$key] }
        return $copy
    }
    if ($Value -is [array]) { return ,@($Value | ForEach-Object { Copy-AssessmentValue $_ }) }
    return $Value
}

function Invoke-AssessmentGrid {
    param([string[]]$CaseId, [bool]$IncludeAssessmentText = $true, [switch]$WithoutCopilotReport)

    $root = Split-Path $PSScriptRoot -Parent
    foreach ($name in 'Helpers','ScenarioEngine','OutputWriter','PbiActivityCollection') {
        Import-Module "$root/modules/$name.psm1" -DisableNameChecking
    }
    $catalogue = Initialize-SkuData -ScriptRoot $root
    $grid = Import-PowerShellDataFile "$PSScriptRoot/../tools/SeatSweep.Grid.psd1" -SkipLimitCheck
    $scenarios = @(Import-Scenarios -Path "$root/scenarios" -WarningAction Stop)
    if (-not $scenarios.Count) { throw 'No scenarios loaded' }

    foreach ($case in Get-AssessmentCase) {
        if ($CaseId -and $case.CaseId -notin $CaseId) { continue }
        $tenant = Copy-AssessmentValue $grid.Tenant
        $tenant.IncludeAssessmentText = $IncludeAssessmentText
        $tenant.SkuData = $catalogue
        $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }
        $tenant.UserLicenseOffTokensMap = @{}
        $ctx = [UserContext]::new()
        if (-not $grid.Shapes.ContainsKey($case.Shape)) { throw "Unknown shape $($case.Shape)" }
        $traits = foreach ($trait in $grid.Shapes[$case.Shape]) {
            if (-not $grid.Traits.ContainsKey($trait)) { throw "Unknown trait $trait" }
            $grid.Traits[$trait]
        }
        foreach ($bag in @($grid.Base) + @($traits) + @($case.Override)) {
            foreach ($key in $bag.Keys) {
                switch ($key) {
                    '_Tenant' {
                        foreach ($k in $bag[$key].Keys) { $tenant[$k] = Copy-AssessmentValue $bag[$key][$k] }
                    }
                    '_TenantData' { $tenant.AvailableData += $bag[$key] }
                    '_MacActivation' {
                        if ($bag[$key]) {
                            $tenant.Lookups.Activations[$ctx.UPN] = @([pscustomobject]@{
                                'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0
                            })
                        }
                    }
                    default { $ctx.$key = Copy-AssessmentValue $bag[$key] }
                }
            }
        }
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $ctx.SkuList = $case.Stack.Split('+')
        $ctx.ActiveUser = [pscustomobject]@{ 'User Principal Name' = $ctx.UPN }
        $monthly = 0d
        if ($ctx.IsLicensed) {
            foreach ($sku in $ctx.SkuList) { $monthly += [decimal](Get-SkuMonthlyPrice $sku) }
            $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        } else {
            $ctx.SkuList = [string[]]@()
            $ctx.Capabilities = @{}
        }
        # Build-UserRow reads AssignedSkus, while scenario evaluation uses SkuList.
        # Supplying only SkuList would silently exclude every target-license record.
        $ctx.AssignedSkus = if ($ctx.IsLicensed) { $ctx.SkuList -join '; ' } else { '[UNLICENSED]' }
        # Match Build-UserContext. The plus-joined stack is a test identifier only.
        $ctx.LicenseFriendly = if ($ctx.IsLicensed) {
            ($ctx.SkuList | ForEach-Object { Resolve-SkuFriendlyName $_ } | Sort-Object) -join '; '
        } else { $ctx.AssignedSkus }
        $ctx.MonthlyCost = [math]::Round($monthly, 2)
        $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $ctx.SkuList -SuiteIncludes $catalogue.SuiteIncludes -DisabledPlans $null

        if ($WithoutCopilotReport) { $tenant.AvailableData = @($tenant.AvailableData -ne 'CopilotData') }
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $scenarios -Context $ctx -TenantContext $tenant)
        if (Get-ScenarioErrorTotal) { throw "Scenario error in $($case.CaseId)" }
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        [pscustomobject]@{
            CaseId = $case.CaseId; Shape = $case.Shape; Stack = $case.Stack; Context = $ctx
            Recommendations = $recs; Row = $row; ReportPeriod = $tenant.ReportPeriod
        }
    }
}
