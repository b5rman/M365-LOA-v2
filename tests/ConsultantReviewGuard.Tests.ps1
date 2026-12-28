using module ../modules/Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot/../modules/Helpers.psm1" -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/ScenarioEngine.psm1" -Force
    $deviceCard = Import-Scenarios -Path "$PSScriptRoot/../scenarios" | Where-Object Tag -CEQ DEVICE_ACCOUNT
}
Describe 'Device account assessment details' {
    It 'keeps the existing protections and the suggested coverage for <Case>' -ForEach @(
        @{Case='general';Expected='Entra ID P1'}
        @{Case='risk';Expected='Entra ID P2'}
        @{Case='both';Expected='Entra ID P2'}
        @{Case='mail';Expected='Microsoft Defender for Office 365 Plan 1'}
        @{Case='general mail';Expected='Entra ID P1 and Microsoft Defender for Office 365 Plan 1'}
        @{Case='both mail';Expected='Entra ID P2 and Microsoft Defender for Office 365 Plan 1'}
        @{Case='no mailbox';Expected=''}
        @{Case='built in';Expected=''}
        @{Case='unknown';Expected=''}
        @{Case='general unmeasured';Expected='Entra ID P1'}
        @{Case='general unenrolled';Expected='Entra ID P1'}
    ) {
        $ctx=[UserContext]@{IsLicensed=$true;IsAccountEnabled=$true;SkuList=@('INTUNE_A_D');ManagedDeviceCount=1}
        if ($Case -match 'general|both') { $ctx.CaPolicies='First;First;Second' }
        if ($Case -match 'risk|both') { $ctx.RiskPolicies='Risk' }
        if ($Case -match 'mail|built in') {
            $ctx.MdoPolicyCoverage='BuiltInProtection;Filter'
            $ctx.MdoCoverageNonBuiltIn=($Case -ne 'built in')
            if ($Case -ne 'no mailbox') { $ctx.MailboxType='UserMailbox' }
        }
        if ($Case -eq 'unknown') { $ctx.MissingDataSources=@('EntraCA') }
        if ($Case -match 'unenrolled') { $ctx.ManagedDeviceCount=0 }
        $loaded=$Case -notmatch 'unmeasured'
        $rec=Invoke-Scenarios -Scenarios @($deviceCard) -Context $ctx -TenantContext @{ManagedDevicesLoaded=$loaded}
        $rec.Tag | Should -BeExactly DEVICE_ACCOUNT
        $rec.Confidence | Should -BeExactly Review
        $rec.Savings | Should -Be 0
        $rec.ComplianceCost | Should -Be 0
        $raw=$rec.Text
        $row=[pscustomobject]@{Assessment=$raw;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Assessment Confidence'='Review'}
        $null=Add-LoaAssessmentPresentation $ctx @($rec) $row D90 @{Devices=$loaded}
        $detail=$row.'Assessment Details'
        $detail | Should -Not -BeNullOrEmpty
        $detail | Should -Not -Match 'exclu|Typical path|license up|CA/MDO'
        $row.Assessment | Should -BeExactly $raw
        $rec.Text | Should -BeExactly $raw
        if ($Expected) {
            $raw | Should -Match 'Typical path: exclude'
            $detail | Should -Match ([regex]::Escape("Consider $Expected or equivalent coverage to maintain these protections."))
            if ($Case -match 'general|both') { $detail | Should -Match '2 Conditional Access policies' }
            if ($Case -match 'risk|both') {
                $detail | Should -Match '1 risk-based Conditional Access policy'
                $detail | Should -Not -Match 'Entra ID P1'
            }
            if ($Case -match 'unmeasured') { $detail | Should -Match 'enrolled and in service' }
            if ($Case -match 'unenrolled') { $detail | Should -Match 'no Intune device enrolled' }
        } else {
            $detail | Should -BeExactly $raw
            $detail | Should -Not -Match 'Entra ID P|Defender for Office'
        }
        # Repeated normalization of an archived supporting detail must not edit another card.
        $row.'All Tags'='OTHER; DEVICE_ACCOUNT'
        $row.'Assessment Details'="Other finding | $raw"
        1..2 | ForEach-Object {
            Set-LoaReviewedEvidence $row D90
            $row.'Assessment Details' | Should -BeExactly "Other finding | $detail"
        }
    }
}
