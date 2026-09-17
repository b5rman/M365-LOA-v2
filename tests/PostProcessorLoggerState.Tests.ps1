# Post-processor imports must not replace the Helpers instance that owns the run logger.

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:planScript = Join-Path $script:repoRoot 'M365-RemediationPlan.ps1'
    $script:docScript = Join-Path $script:repoRoot 'M365-RemediationDoc.ps1'
    $script:helpersModule = Join-Path $script:repoRoot 'modules\Helpers.psm1'

    function script:New-PostProcessorFixture {
        param([Parameter(Mandatory)][string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [pscustomobject]@{
                'User Principal Name' = 'sizer@contoso.com'; 'Display Name' = 'Sizing User'; 'Department' = 'Operations'
                'All Tags' = 'E3_TO_E1'; 'Estimated Annual Savings (EUR)' = '150'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = '476'
                'Assessment' = 'Web and mobile use supports review of a lower base license.'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        @(
            [pscustomobject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5; 'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_SkuInventory_$Ts.csv") -NoTypeInformation -Encoding UTF8
    }

    function script:Start-RunLogger {
        param([Parameter(Mandatory)][string]$Folder)
        Import-Module $script:helpersModule -Force -DisableNameChecking
        return Initialize-LogFile -OutputFolder $Folder
    }

    function script:Assert-RunLogContains {
        param([Parameter(Mandatory)][string]$LogPath, [Parameter(Mandatory)][string]$Marker)
        (Get-Content -LiteralPath $LogPath -Raw) | Should -BeLike "*$Marker*"
    }

    function script:Get-RenderedPlan {
        param([Parameter(Mandatory)][string]$Folder)
        $html = Get-Content -LiteralPath (Join-Path $Folder 'M365_RemediationPlan_20990101_000000.html') -Raw
        $match = [regex]::Match($html, 'const REMPLAN\s*=\s*(\{.*\});')
        $match.Success | Should -BeTrue
        return $match.Groups[1].Value | ConvertFrom-Json
    }
}

AfterAll {
    Remove-Module Helpers -ErrorAction SilentlyContinue
}

Describe 'Remediation post-processors preserve the current run logger' {
    It 'keeps the original log active after the plan renderer and retains initialized SKU pricing' {
        $folder = Join-Path $TestDrive 'plan-logger'
        New-PostProcessorFixture -Folder $folder
        $logPath = Start-RunLogger -Folder $folder
        Write-Log 'plan logger before marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'plan logger before marker'

        & $script:planScript -OutputFolder $folder -TenantName 'Contoso' *> $null
        $plan = Get-RenderedPlan -Folder $folder
        $plan.TargetLicense.CurrentBaseAnnualEUR | Should -BeGreaterThan 0
        $plan.TargetLicense.TargetBaseAnnualEUR | Should -BeGreaterThan 0

        Write-Log 'plan logger final marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'plan logger final marker'
    }

    It 'keeps the original log active after the payload-only document renderer and emits valid priced payload JSON' {
        $folder = Join-Path $TestDrive 'doc-logger'
        New-PostProcessorFixture -Folder $folder
        $logPath = Start-RunLogger -Folder $folder
        Write-Log 'doc logger before marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'doc logger before marker'

        & $script:docScript -OutputFolder $folder -CustomerName 'Contoso' -PayloadOnly *> $null
        $payload = Get-Content -LiteralPath (Join-Path $folder 'M365_RemediationProposal_20990101_000000.json') -Raw | ConvertFrom-Json
        $payload.plan.TargetLicense.CurrentBaseAnnualEUR | Should -BeGreaterThan 0
        $payload.plan.TargetLicense.TargetBaseAnnualEUR | Should -BeGreaterThan 0

        Write-Log 'doc logger final marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'doc logger final marker'
    }

    It 'keeps one initialized logger through plan then document rendering in the same process' {
        $folder = Join-Path $TestDrive 'sequential-logger'
        New-PostProcessorFixture -Folder $folder
        $logPath = Start-RunLogger -Folder $folder
        Write-Log 'sequential logger before marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'sequential logger before marker'

        & $script:planScript -OutputFolder $folder -TenantName 'Contoso' *> $null
        & $script:docScript -OutputFolder $folder -CustomerName 'Contoso' -PayloadOnly *> $null
        (Get-RenderedPlan -Folder $folder).TargetLicense.CurrentBaseAnnualEUR | Should -BeGreaterThan 0
        ((Get-Content -LiteralPath (Join-Path $folder 'M365_RemediationProposal_20990101_000000.json') -Raw | ConvertFrom-Json).plan.TargetLicense.CurrentBaseAnnualEUR) | Should -BeGreaterThan 0

        Write-Log 'sequential logger final marker'
        Assert-RunLogContains -LogPath $logPath -Marker 'sequential logger final marker'
    }

    It 'renders plan and payload-only document in a standalone fresh process' {
        $folder = Join-Path $TestDrive 'fresh-process'
        New-PostProcessorFixture -Folder $folder
        $runner = Join-Path $TestDrive 'run-post-processors.ps1'
        @"
param([string]`$PlanScript, [string]`$DocScript, [string]`$OutputFolder)
`$ErrorActionPreference = 'Stop'
& `$PlanScript -OutputFolder `$OutputFolder -TenantName 'Contoso'
& `$DocScript -OutputFolder `$OutputFolder -CustomerName 'Contoso' -PayloadOnly
"@ | Set-Content -LiteralPath $runner -Encoding UTF8

        & $PSHOME\pwsh -NoProfile -File $runner -PlanScript $script:planScript -DocScript $script:docScript -OutputFolder $folder
        $LASTEXITCODE | Should -Be 0
        (Get-RenderedPlan -Folder $folder).TargetLicense.CurrentBaseAnnualEUR | Should -BeGreaterThan 0
        ((Get-Content -LiteralPath (Join-Path $folder 'M365_RemediationProposal_20990101_000000.json') -Raw | ConvertFrom-Json).plan.TargetLicense.CurrentBaseAnnualEUR) | Should -BeGreaterThan 0
    }
}
