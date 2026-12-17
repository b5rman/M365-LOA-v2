BeforeAll {
    foreach ($m in 'Helpers','AssessmentText','RemediationText','ReportSnapshot') {
        Import-Module "$PSScriptRoot/../modules/$m.psm1" -DisableNameChecking
    }
    function New-ReviewRow($Tag,$Summary,$Details) {
        [pscustomobject]@{'All Tags'=$Tag;'Assessment Summary'=$Summary;'Assessment Details'=$Details
            'Assigned Licenses'='SPE_E5';'Estimated Annual Savings (EUR)'=120;'Copilot Plan Evidence'=''}
    }
}
Describe 'Presentation of trial and alternative opportunities' {
    BeforeEach {
        $sku=[pscustomobject]@{SkuPartNumber='SPE_E5';'Paid Seats'=0;'Trial Seats'=2;'Seat Split'='Verified'
            Total=2;ConsumedUnits=2;Available=0;'Monthly Unit Price (EUR)'='10,00';'Pricing Known'='True'}
    }
    It 'qualifies even fully assigned trials without changing any amount' {
        $trial=Get-LoaTrialProductMap @($sku)
        $trial['SPE_E5'] | Should -Be 'Trial'
        $row=New-ReviewRow DORMANT 'The €120 annual estimate applies to license reassignment.' 'Sign-in evidence.'
        Set-LoaReviewedEvidence $row D90 $trial
        $row.'Assessment Summary' | Should -Match '€120.*list.price.*trial'
        $row.'Estimated Annual Savings (EUR)' | Should -Be 120
        $row.'Assigned Licenses' | Should -BeExactly SPE_E5
    }
    It 'does not infer trial assignment in mixed pools, inconsistent inventories or old exports' {
        $sku.'Paid Seats'=1
        $sku.'Trial Seats'=1
        $trial=Get-LoaTrialProductMap @($sku)
        $trial['SPE_E5'] | Should -Be 'Mixed'
        $row=New-ReviewRow DORMANT 'The €120 annual estimate applies to license reassignment.' 'Evidence.'
        Set-LoaReviewedEvidence $row D90 $trial
        $row.'Assessment Summary' | Should -Not -Match 'this trial license'
        $sku.Available=1
        (Get-LoaTrialProductMap @($sku)).Count | Should -Be 0
        (Get-LoaTrialProductMap @([pscustomobject]@{SkuPartNumber='SPE_E5';'Is Trial'='True'})).Count | Should -Be 0
    }
    It 'does not attribute a paid add-on saving to a separate <_> subscription' -ForEach @('Trial','Mixed') {
        $kind=$_
        $summary='The estimate applies to the separate Power BI Pro license.'
        $row=New-ReviewRow DUPLICATE $summary 'Power BI Pro is already included in the suite.'
        $row.'Assigned Licenses'='SPE_E5; POWER_BI_PRO'
        $row | Add-Member NoteProperty 'Savings Breakdown' 'DUPLICATE=120.00'
        Set-LoaReviewedEvidence $row D90 @{SPE_E5=$kind}
        $row.'Assessment Summary' | Should -BeExactly $summary
        $row.'Estimated Annual Savings (EUR)' | Should -Be 120
        $row.'Assessment Summary'+=' The subscription includes trial seats. Actual savings depend on which seats are billed.'
        Set-LoaReviewedEvidence $row D90 @{SPE_E5=$kind}
        $row.'Assessment Summary' | Should -BeExactly $summary
    }
    It 'distinguishes an uncertain billed seat from a confirmed all-trial assignment' {
        $row=New-ReviewRow DORMANT 'The €120 annual estimate applies to license reassignment.' 'Sign-in evidence.'
        Set-LoaReviewedEvidence $row D90 @{SPE_E5='Mixed'}
        $row.'Assessment Summary' | Should -Match 'which seats are billed'
        $row.'Assessment Summary' | Should -Not -Match 'value for trial licenses'
        $archived=$row.'Assessment Summary'
        Set-LoaReviewedEvidence $row D90 @{SPE_E5='Mixed'}
        $row.'Assessment Summary' | Should -BeExactly $archived
    }
    It 'requires positive savings and verified subscription evidence for every possible source' {
        $trial=@{SPE_E5='Trial';POWER_BI_PRO='Trial'}
        $row=New-ReviewRow DORMANT 'Estimate.' 'Evidence.'
        $row.'Assigned Licenses'='SPE_E5; POWER_BI_PRO'
        foreach ($amount in '0,00','-120.00','') {
            $row.'Estimated Annual Savings (EUR)'=$amount
            Get-LoaTrialEstimateKind $row $trial | Should -BeNullOrEmpty
        }
        $row.'Estimated Annual Savings (EUR)'='€1.200,50'
        Get-LoaTrialEstimateKind $row $trial | Should -Be Trial
        $trial.POWER_BI_PRO='Mixed'
        Get-LoaTrialEstimateKind $row $trial | Should -Be Mixed
        $row.'Assigned Licenses'=''
        Get-LoaTrialEstimateKind $row $trial | Should -BeNullOrEmpty
    }
    It 'retains a <_> estimate beside a confirmed free license in live and archived evidence' -ForEach @('Trial','Mixed') {
        $kind=$_
        $catalogue=Initialize-SkuData -ScriptRoot (Split-Path $PSScriptRoot) -WarningAction SilentlyContinue
        $free=[pscustomobject]@{SkuPartNumber='POWER_BI_STANDARD';'Monthly Unit Price (EUR)'='0,00';'Pricing Known'='False';ConsumedUnits=1}
        if ($kind -eq 'Mixed') { $sku.'Paid Seats'=1; $sku.'Trial Seats'=1 }
        $subscription=@{Status='Enabled';ListComplete=$true;PaidLicenses=$sku.'Paid Seats';TrialLicenses=$sku.'Trial Seats';UnclassifiedSubscriptions=0}
        $inventory=@{LkpSubscription=@{SPE_E5=$subscription};SubscribedSkus=@(
            @{SkuPartNumber='SPE_E5';PrepaidUnits=@{Enabled=2;Warning=0};ConsumedUnits=2}
            @{SkuPartNumber=$free.SkuPartNumber;PrepaidUnits=@{Enabled=1;Warning=0};ConsumedUnits=1}
        )}
        $live=(New-LoaPresentationEvidence $inventory @{SkuData=$catalogue}).TrialProducts
        $archived=Get-LoaTrialProductMap @($sku,$free)
        foreach ($map in $live,$archived) {
            $row=New-ReviewRow DORMANT 'The €120 annual estimate applies to license reassignment.' 'Sign-in evidence.'
            $row.'Assigned Licenses'='POWER_BI_STANDARD; SPE_E5'
            Get-LoaTrialEstimateKind $row $map | Should -Be $kind
            Set-LoaReviewedEvidence $row D90 $map
            $row.'Assessment Summary' | Should -Match 'trial licenses|trial seats'
            $row.'Assigned Licenses'='POWER_BI_STANDARD'
            Get-LoaTrialEstimateKind $row $map | Should -BeNullOrEmpty
        }
        $row.'Assigned Licenses'='POWER_BI_STANDARD; SPE_E5'
        $free.'Monthly Unit Price (EUR)'='12,50'
        $free.'Pricing Known'='True'
        Get-LoaTrialEstimateKind $row (Get-LoaTrialProductMap @($sku,$free)) | Should -BeNullOrEmpty
        $free.SkuPartNumber='UNKNOWN_PRODUCT'
        $free.'Monthly Unit Price (EUR)'='0'
        $free.'Pricing Known'='False'
        $row.'Assigned Licenses'='UNKNOWN_PRODUCT; SPE_E5'
        Get-LoaTrialEstimateKind $row (Get-LoaTrialProductMap @($sku,$free)) | Should -BeNullOrEmpty
    }
    It 'does not qualify zero-price or entirely paid products as trial value' {
        $sku.'Monthly Unit Price (EUR)'='0'
        (Get-LoaTrialProductMap @($sku)).Count | Should -Be 0
        $sku.'Monthly Unit Price (EUR)'='15'
        $sku.'Paid Seats'=2
        $sku.'Trial Seats'=0
        (Get-LoaTrialProductMap @($sku)).Count | Should -Be 0
    }
    It 'uses the verified live subscription split and protects unconfirmed quantities' {
        $subscription=@{Status='Enabled';ListComplete=$true;PaidLicenses=0;TrialLicenses=2;UnclassifiedSubscriptions=0}
        $inventory=@{LkpSubscription=@{SPE_E5=$subscription};SubscribedSkus=@(
            @{SkuPartNumber='SPE_E5';PrepaidUnits=@{Enabled=2;Warning=0};ConsumedUnits=2}
        )}
        $tenant=@{SkuData=@{MonthlyPrices=@{SPE_E5=10}}}
        (New-LoaPresentationEvidence $inventory $tenant).TrialProducts['SPE_E5'] | Should -Be Trial
        $tenant.SkuData.MonthlyPrices.SPE_E5=0
        (New-LoaPresentationEvidence $inventory $tenant).TrialProducts.Count | Should -Be 0
        $tenant.SkuData.MonthlyPrices.SPE_E5=10
        $subscription.ListComplete=$false
        (New-LoaPresentationEvidence $inventory $tenant).TrialProducts.Count | Should -Be 0
    }
    It 'identifies actual base moves with overlapping actions without adding opportunities' {
        $tl=@{Users=@(foreach($id in 'a','b','c') {
            [pscustomobject]@{UPN=$id;Population='Assessed';CurrentBaseSku='A';TargetBaseSku=$(if($id -eq 'c'){'A'}else{'B'})}
        })}
        $actions=@{a='NEVER_SIGNED_IN';b='ONBOARDING_WATCH';c='ONBOARDING_WATCH'}
        $note=Get-LoaRightSizingNote $tl $actions
        $note | Should -Match '1 account.*onboarding'
        $note | Should -Match '1 account.*alternative.*recovery'
        $note | Should -Not -Match '€|2 accounts'
        Get-LoaRightSizingNote $tl @{} | Should -BeNullOrEmpty
    }
}
Describe 'Reviewed evidence on live and archived rows' {
    It 'preserves single-card protection evidence without repeating the recommendation' {
        $line='Defer the current assignment. Preserve Exchange data loss prevention coverage.'
        $row=New-ReviewRow SHARED_MAILBOX $line "$line Shared mailbox (0 MB) is under 50 GB. An Exchange data loss prevention policy covers this mailbox."
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Match 'shared mailbox.*may.*Exchange data loss prevention'
        $row.'Assessment Details' | Should -Match '^Shared mailbox \(0 MB\).*policy covers'
        $row.'Assessment Summary' | Should -Not -Match 'Defer|Preserve'
    }
    It 'only claims observed Copilot use when supported and keeps independent findings aligned' {
        $line='Defer the desktop license change. Review Copilot use and preserve the access it requires before changing licenses. Preserve Exchange data loss prevention coverage.'
        $row=New-ReviewRow 'ADMIN_REVIEW; NEVER_ACTIVATED' $line "First. | $line No desktop Office activations."
        $row.'Copilot Plan Evidence'='Verified prompt in the audit log'
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Match 'Copilot activity.*Exchange data loss prevention'
        $row.'Assessment Details' | Should -BeExactly 'First. | No desktop Office activations.'
        $row=New-ReviewRow NEVER_ACTIVATED $line "$line No desktop Office activations."
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Not -Match 'recorded Copilot activity'
    }
    It 'uses plain language for missing data even without a detail or finding' {
        $row=New-ReviewRow '' 'No license is assigned. Unavailable data includes ActiveUserDetail; M365AppPlatform; ArchiveSize.' ''
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Match 'No license is assigned.*incomplete'
        $row.'Assessment Summary' | Should -Not -Match 'ActiveUserDetail|M365AppPlatform|ArchiveSize'
    }
    It 'keeps Conditional Access advisory and preserves protection' {
        $row=New-ReviewRow CA_COMPLIANCE 'This account is unlicensed.' 'The policies still apply to the account technically; however, purchasing Entra ID P1 for a license-less account is rarely realistic -- review whether the account can be excluded.'
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Details' | Should -Match 'approved.*exception.*protection'
        $row.'Assessment Details' | Should -Not -Match 'rarely realistic'
    }
    It 'preserves custom checks and separates mail and sign-in protection in reviewed packages' {
        $checks=@('Decision per population: license up or rescope','Additional owner condition.')
        $display=[pscustomobject]@{Status='Reviewed';Lead='';Actions=@();Checks=$checks}
        $package=[pscustomobject]@{Tags=@('CA_MDO_COMBINED');Display=$display;Prerequisites=$checks}
        $original=$package
        $package=ConvertTo-LoaCompliancePackage $original
        $original.Display.Checks | Should -Contain 'Decision per population: license up or rescope'
        $package.Display.Checks | Should -Contain 'Additional owner condition.'
        $package.Display.Checks | Should -Not -Contain 'Decision per population: license up or rescope'
        $package.Display.Checks -join ' ' | Should -Match 'sign-in.*mail.*approval'
        $package.Prerequisites | Should -Be $package.Display.Checks
    }
}
