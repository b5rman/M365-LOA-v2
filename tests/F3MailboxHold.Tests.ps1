using module ..\modules\Classes.psm1

# Card 265 (F3 to F1) keeps a mailbox that may still be needed. F1 gives no right to use one. Where the downgrade
# would leave no verified independent mailbox, any one of six conditions holds it at EUR 0 (owner decision
# 2026-12-14). Every account, name and value here is synthetic.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\TargetLicense.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6>$null
    $script:all = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:s265 = $script:all | Where-Object Tag -eq 'F3_TO_F1'
    $script:s278 = $script:all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY'
    $script:actions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..\remediation\RemediationActions.json')
    $script:upn = 'f3user@test.invalid'
    $script:manual = 'Before switching to F1, verify that this mailbox is no longer required, that no delegates or forwarding rules depend on it, and that the user does not require access to shared mailboxes.'
    $script:limitBytes = [long]104857600

    # An idle F3 member whose mailbox is measured and unused: zero mail, 1 MB stored, nothing forwarded, no archive.
    # Teams use keeps 050's no-activity removal off the account.
    # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
    function script:New-F3Ctx([string[]]$Skus = @('SPE_F1'), [hashtable]$Off = @{}) {
        if ($Skus -contains 'SPE_F1' -or $Skus -contains 'Microsoft_365_F3_EEA_(no_Teams)') { $Skus = @($Skus) + 'E3_VDA_only' }
        $c = [UserContext]::new()
        $c.UPN = $script:upn; $c.IsLicensed = $true; $c.IsAccountEnabled = $true
        $c.CaPolicies = ''; $c.RiskPolicies = ''; $c.MdoPolicyCoverage = ''
        $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'; $c.ForwardingTarget = ''
        $c.HasArchiveMailbox = $false; $c.AutoExpandingArchive = $false; $c.HasCrossPremisesArchive = $false; $c.ArchiveStatus = 'None'
        $c.SignInDataLoaded = $true; $c.LastSignIn = '2025-03-01'; $c.DaysSinceSignIn = 10
        $c.SkuList = $Skus; $c.AssignedSkus = $Skus -join '; '
        $c.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:sku.SuiteIncludes -LicenseOffTokens $Off
        [decimal]$monthly = 0; foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $c.MonthlyCost = $monthly; $c.AnnualCost = [math]::Round($monthly * 12, 2)
        $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
        $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '1048576' }
        $c.MailboxSizeMB = 1
        $c.TeamsChatMsg = 5; $c.HasAnyActivity = $true
        $c
    }
    function script:New-F3Tenant([hashtable]$OffTokens = @{}, [bool]$ExoConnected = $true, [switch]$NoEmailAppReport) {
        $tokens = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'TeamsDeviceData')
        if (-not $NoEmailAppReport) { $tokens += 'EmailAppUsageData' }
        $off = @{}; if ($OffTokens.Count) { $off[$script:upn] = $OffTokens }
        @{ SkuData = $script:sku; AvailableData = $tokens; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true
           BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $off; Lookups = @{ Activations = @{} }
           ExoConnected = $ExoConnected
           ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0
                               DlpUserScope = @{}; DlpSenderGroups = @{}
                               DlpIdentityUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:upn), [StringComparer]::OrdinalIgnoreCase) } }
    }
    function script:Invoke-265($Ctx, $Tenant, $Prior = @{}) {
        if ($null -eq $Tenant) { $Tenant = script:New-F3Tenant }
        & $script:s265.Evaluate $Ctx $Prior $Tenant
    }
    function script:New-Claim([string]$Tag, [string[]]$Flagged) {
        $claim = [Recommendation]::new(); $claim.Tag = $Tag; $claim.Savings = 10
        if ($Flagged) { $claim.Metadata['FlaggedSkus'] = $Flagged }
        @{ $Tag = @($claim) }
    }
    function script:Get-Run($Ctx, $Tenant) {
        if ($null -eq $Tenant) { $Tenant = script:New-F3Tenant }
        $recs = @(Invoke-Scenarios $script:all $Ctx $Tenant)
        $row = Build-UserRow -Context $Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory $recs) -SkuInventoryData @{}
        $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:sku
        @{ Recs = $recs; Row = $row; Csv = $csv; Plan = $plan
           Packaged = @($plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ } | ForEach-Object { $_.Tags }) }
    }
    function script:Get-Card($Run, [string]$Tag) { $Run.Recs | Where-Object Tag -eq $Tag }
    function script:Get-Booked($Run) { ConvertTo-StableDecimal $Run.Row.'Estimated Annual Savings (EUR)' }
    function script:Assert-Held($Rec) {
        $Rec.Savings | Should -Be 0d
        $Rec.Tier | Should -Be 2
        $Rec.Confidence | Should -Be 'Review'
        $Rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $Rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $Rec.Metadata.ContainsKey('ReliedUponSkus') | Should -BeFalse
        $Rec.Text | Should -Match 'no saving is booked'
        $Rec.Text | Should -Not -Match 'Potential annual savings|would reduce|would otherwise|would free'
        $Rec.Text | Should -BeLikeExactly "*$($script:manual)*"
    }
}

Describe 'Get-LoaMailboxNeed: why a mailbox may still be needed' {
    It 'finds no reason on a measured, unused mailbox' {
        $need = Get-LoaMailboxNeed -Ctx (script:New-F3Ctx) -Tenant (script:New-F3Tenant)
        $need.HasMailbox | Should -BeTrue
        $need.EmailMeasuredZero | Should -BeTrue
        @($need.Reasons).Count | Should -Be 0
    }

    It 'gives <Code> alone for <Name>' -ForEach @(
        @{ Name = 'an Exchange sweep that did not connect'; Code = 'ExoUnread'; Tenant = @{ ExoConnected = $false } }
        @{ Name = 'no email activity row'; Code = 'EmailUnmeasured'; Set = { param($c) $c.Email = $null } }
        @{ Name = 'an email activity report that failed for the account'; Code = 'EmailUnmeasured'; Set = { param($c) $c.MissingDataSources = @('EmailActivity') } }
        @{ Name = 'a blank send count'; Code = 'EmailUnmeasured'; Set = { param($c) $c.Email.'Send Count' = '' } }
        @{ Name = 'a blank receive count'; Code = 'EmailUnmeasured'; Set = { param($c) $c.Email.'Receive Count' = '' } }
        @{ Name = 'a row without a read count'; Code = 'EmailUnmeasured'; Set = { param($c) $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0' } } }
        @{ Name = 'forwarding to an internal address'; Code = 'Forwarding'; Set = { param($c) $c.ForwardingTarget = 'colleague@test.invalid' } }
        @{ Name = 'forwarding to an external address'; Code = 'Forwarding'; Set = { param($c) $c.ForwardingTarget = 'someone@elsewhere.invalid' } }
        @{ Name = 'an archive in the usage report'; Code = 'Archive'; Set = { param($c) $c.HasArchiveMailbox = $true } }
        @{ Name = 'an archive the sweep reads as active'; Code = 'Archive'; Set = { param($c) $c.ArchiveStatus = 'Active' } }
        @{ Name = 'a cloud archive beside an on-premises mailbox'; Code = 'Archive'; Set = { param($c) $c.HasCrossPremisesArchive = $true } }
        @{ Name = 'an auto-expanding archive'; Code = 'Archive'; Set = { param($c) $c.AutoExpandingArchive = $true } }
        @{ Name = 'one byte over 100 MB'; Code = 'StoredMail'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '104857601' } }
        @{ Name = 'no mailbox usage row'; Code = 'SizeUnread'; Set = { param($c) $c.Mailbox = $null } }
        @{ Name = 'a row without the bytes field'; Code = 'SizeUnread'; Set = { param($c) $c.Mailbox = [pscustomobject]@{ 'Item Count' = '1' } } }
        @{ Name = 'a blank size'; Code = 'SizeUnread'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '' } }
        @{ Name = 'a malformed size'; Code = 'SizeUnread'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '1.5E8' } }
        @{ Name = 'a negative size'; Code = 'SizeUnread'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '-1' } }
        @{ Name = 'POP3 use'; Code = 'BasicProtocols'; Set = { param($c) $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'Yes' } } }
        @{ Name = 'IMAP use'; Code = 'BasicProtocols'; Set = { param($c) $c.EmailApp = [pscustomobject]@{ 'IMAP4 App' = 'True' } } }
        @{ Name = 'SMTP use'; Code = 'BasicProtocols'; Set = { param($c) $c.EmailApp = [pscustomobject]@{ 'SMTP App' = '2026-01-01' } } }
        @{ Name = 'an email app report that was not downloaded'; Code = 'ProtocolsUnread'; Tenant = @{ NoEmailAppReport = $true } }
        @{ Name = 'a service account name'; Code = 'ServiceAccount'; Set = { param($c) $c.UPN = 'svc_scan@test.invalid' } }
    ) {
        $c = script:New-F3Ctx
        if ($Set) { & $Set $c }
        $t = if ($Tenant) { script:New-F3Tenant @Tenant } else { script:New-F3Tenant }
        $need = Get-LoaMailboxNeed -Ctx $c -Tenant $t
        $need.HasMailbox | Should -BeTrue
        @($need.Reasons) | Should -Be @($Code)
    }

    It 'does not take a tenant context without the Exchange connected flag for a read sweep' {
        $t = script:New-F3Tenant; $t.Remove('ExoConnected')
        @((Get-LoaMailboxNeed -Ctx (script:New-F3Ctx) -Tenant $t).Reasons) | Should -Be @('ExoUnread')
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD')
        $rec = script:Invoke-265 -Ctx $c -Tenant $t
        script:Assert-Held $rec
    }

    It 'gives no reason for <Name>' -ForEach @(
        @{ Name = 'a mailbox one byte under 100 MB'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '104857599' } }
        @{ Name = 'a mailbox of exactly 100 MB'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '104857600' } }
        @{ Name = 'protocol cells that say not used'; Set = { param($c) $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'False'; 'IMAP4 App' = '0'; 'SMTP App' = 'No' } } }
        @{ Name = 'an account absent from a downloaded email app report'; Set = { param($c) $c.EmailApp = $null } }
        @{ Name = 'an admin-style name'; Set = { param($c) $c.UPN = 'admin_ops@test.invalid' } }
    ) {
        $c = script:New-F3Ctx; & $Set $c
        @((Get-LoaMailboxNeed -Ctx $c -Tenant (script:New-F3Tenant)).Reasons).Count | Should -Be 0
    }

    Context 'an F3 account whose mailbox plan is switched off and that has no other mailbox' {
        BeforeAll {
            function script:New-SwitchedOff([string]$Sku) {
                $c = script:New-F3Ctx @($Sku) @{ $Sku = @('EXCHANGEDESKLESS') }
                $c.MailboxType = ''; $c.MailboxLocation = 'None'; $c.Mailbox = $null; $c.MailboxSizeMB = $null; $c.Email = $null
                $c
            }
            function script:New-OffTenant([string]$Sku) { script:New-F3Tenant -OffTokens @{ $Sku = @('EXCHANGEDESKLESS') } }
        }
        It 'has no mailbox to keep on <Sku>' -ForEach @(@{ Sku = 'SPE_F1' }, @{ Sku = 'DESKLESSPACK' }) {
            $need = Get-LoaMailboxNeed -Ctx (script:New-SwitchedOff $Sku) -Tenant (script:New-OffTenant $Sku)
            $need.HasMailbox | Should -BeFalse
            $need.EmailMeasuredZero | Should -BeFalse
            @($need.Reasons).Count | Should -Be 0
        }
        It 'has something to keep again with <Name>' -ForEach @(
            @{ Name = 'a mailbox record'; Set = { param($c) $c.MailboxType = 'UserMailbox' } }
            @{ Name = 'a mailbox usage row'; Set = { param($c) $c.Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '0' } } }
            @{ Name = 'an archive'; Set = { param($c) $c.HasArchiveMailbox = $true } }
            @{ Name = 'an archive only the sweep reports'; Set = { param($c) $c.ArchiveStatus = 'Active' } }
            @{ Name = 'forwarding'; Set = { param($c) $c.ForwardingTarget = 'someone@elsewhere.invalid' } }
        ) {
            $c = script:New-SwitchedOff 'SPE_F1'; & $Set $c
            (Get-LoaMailboxNeed -Ctx $c -Tenant (script:New-OffTenant 'SPE_F1')).HasMailbox | Should -BeTrue
        }
        It 'does not take an unread mailbox for no mailbox' {
            $t = script:New-F3Tenant -OffTokens @{ SPE_F1 = @('EXCHANGEDESKLESS') } -ExoConnected $false
            $need = Get-LoaMailboxNeed -Ctx (script:New-SwitchedOff 'SPE_F1') -Tenant $t
            $need.HasMailbox | Should -BeTrue
            @($need.Reasons) | Should -Contain 'ExoUnread'
        }
        It 'books as before, without the manual check' {
            $rec = script:Invoke-265 (script:New-SwitchedOff 'SPE_F1') (script:New-OffTenant 'SPE_F1')
            $rec.Savings | Should -Be 76.32d
            $rec.Text | Should -Not -BeLike "*$($script:manual)*"
            $rec.Text | Should -Not -Match 'zero email activity'
        }
    }
}

Describe 'Card 265 holds the downgrade of a mailbox that may still be needed' {
    It 'books <Saving> on a measured, unused <Sku> mailbox and asks for the manual check' -ForEach @(
        @{ Sku = 'SPE_F1'; Saving = 76.32d }
        @{ Sku = 'DESKLESSPACK'; Saving = 11.40d }
    ) {
        $rec = script:Invoke-265 (script:New-F3Ctx @($Sku))
        $rec.Savings | Should -Be $Saving
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -Be 'Medium'
        $rec.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $rec.Text | Should -Match 'shows zero email activity and zero OneDrive usage'
        $rec.Text | Should -BeLikeExactly "*$($script:manual)*Potential annual savings*"
    }

    It 'holds at EUR 0 and says why: <Name>' -ForEach @(
        @{ Name = 'Exchange data not read'; Tenant = @{ ExoConnected = $false }; Says = 'Exchange Online mailbox data is not available for this account, so hold status and mailbox use could not be checked -- confirm no hold or retention policy applies.' }
        @{ Name = 'no email row'; Set = { param($c) $c.Email = $null }; Says = 'The email activity report gives no measured zero for this account.' }
        @{ Name = 'forwarding'; Set = { param($c) $c.ForwardingTarget = 'colleague@test.invalid' }; Says = 'Mail is forwarded to another address.' }
        @{ Name = 'an archive'; Set = { param($c) $c.HasArchiveMailbox = $true }; Says = 'An archive mailbox is active.' }
        @{ Name = 'stored mail'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '104857601'; $c.MailboxSizeMB = 100 }; Says = 'The mailbox stores more than 100 MB of mail.' }
        @{ Name = 'an unread size'; Set = { param($c) $c.Mailbox = $null; $c.MailboxSizeMB = $null }; Says = 'The stored mail size was not read.' }
        @{ Name = 'basic protocols'; Set = { param($c) $c.EmailApp = [pscustomobject]@{ 'SMTP App' = 'Yes' } }; Says = 'The account uses POP3, IMAP or SMTP.' }
        @{ Name = 'no email app report'; Tenant = @{ NoEmailAppReport = $true }; Says = 'The email app usage report was not available.' }
        @{ Name = 'a service account name'; Set = { param($c) $c.UPN = 'noreply@test.invalid' }; Says = 'The account appears to be a service or device account.' }
    ) {
        $c = script:New-F3Ctx
        if ($Set) { & $Set $c }
        $t = if ($Tenant) { script:New-F3Tenant @Tenant } else { script:New-F3Tenant }
        $rec = script:Invoke-265 $c $t
        script:Assert-Held $rec
        $rec.Text | Should -BeLikeExactly "*The mailbox may still be needed. *$Says*"
    }

    It 'never says zero email activity where the report measured none' -ForEach @(
        @{ Name = 'no row'; Set = { param($c) $c.Email = $null } }
        @{ Name = 'a blank cell'; Set = { param($c) $c.Email.'Read Count' = '' } }
    ) {
        $c = script:New-F3Ctx; & $Set $c
        $held = script:Invoke-265 $c
        $held.Text | Should -Not -Match 'zero email activity|No activity detected'
        $held.Text | Should -Match 'its email activity was not measured'
        $kept = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); & $Set $kept
        $booked = script:Invoke-265 $kept
        $booked.Savings | Should -BeGreaterThan 0
        $booked.Text | Should -Not -Match 'zero email activity|No activity detected'
    }

    It 'says no activity was detected only where the email report measured zero' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.TeamsChatMsg = 0; $c.HasAnyActivity = $false
        (script:Invoke-265 $c).Text | Should -Match 'No activity detected'
        $c.Email = $null
        $kept = script:Invoke-265 $c
        $kept.Savings | Should -BeGreaterThan 0
        $kept.Text | Should -Not -Match 'No activity detected'
    }

    It 'names the Cloud PC beside the hold, and keeps the manual check on the Cloud PC card' {
        $c = script:New-F3Ctx; $c.SkuList = @('SPE_F1'); $c.HasCpcEnterprise = $true
        $plain = script:Invoke-265 $c
        $plain.Text | Should -Match 'would break the Cloud PC assignment'
        $plain.Text | Should -BeLikeExactly "*$($script:manual)*"
        $c.ForwardingTarget = 'colleague@test.invalid'
        $held = script:Invoke-265 $c
        script:Assert-Held $held
        $held.Text | Should -Match 'Cloud PC'
    }

    It 'still says who to ask about a litigation hold on a held card' {
        $c = script:New-F3Ctx; $c.IsLitigationHold = $true; $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = @('LitigationHold')
        $c.ForwardingTarget = 'colleague@test.invalid'
        $rec = script:Invoke-265 $c
        script:Assert-Held $rec
        $rec.Text | Should -Match 'CAUTION: this mailbox'
    }
}

Describe 'Card 265 keeps the mailbox on a standalone Exchange Online plan' {
    It 'books <Saving> and keeps email on Plan 1 beside <Sku>' -ForEach @(
        @{ Sku = 'SPE_F1'; Saving = 76.32d }
        @{ Sku = 'DESKLESSPACK'; Saving = 11.40d }
    ) {
        $c = script:New-F3Ctx @($Sku, 'EXCHANGESTANDARD'); $c.ForwardingTarget = 'colleague@test.invalid'
        $rec = script:Invoke-265 $c
        $rec.Savings | Should -Be $Saving
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD')
        $rec.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        $rec.Text | Should -BeLikeExactly '*Email stays on *(Plan 1): keep that license.*'
        $rec.Text | Should -Not -Match 'data loss prevention|if email is not needed|mailbox entitlement|stored content'
        $rec.Text | Should -Not -BeLike "*$($script:manual)*"
    }

    It 'says the plan keeps the mailbox when only the DLP right is missing for a held guest' {
        $guest = [Recommendation]::new(); $guest.Tag = 'GUEST_REVIEW'; $guest.Savings = 0
        $guest.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@('SPE_F1')
        $rec = script:Invoke-265 -Ctx (script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD')) -Prior @{ GUEST_REVIEW = @($guest) }
        $rec.Savings | Should -Be 0d
        @($rec.Metadata['MailboxHeldSkus']) | Should -Be @('EXCHANGESTANDARD')
        $rec.Text | Should -BeLikeExactly '*(Plan 1) keeps the mailbox, but no license that stays is shown to keep the Exchange data loss prevention right.*'
        $rec.Text | Should -Not -Match 'No other license on this account is shown to keep the mailbox'
        $rec.Text | Should -Not -BeLike "*$($script:manual)*"
        $without = (script:Invoke-265 -Ctx (script:New-F3Ctx) -Prior @{ GUEST_REVIEW = @($guest) }).Text
        $without | Should -Match 'No other license on this account is shown to keep the mailbox'
        $without | Should -BeLikeExactly "*$($script:manual)*"
    }

    It 'names the kept plan on the Cloud PC card too, and leaves the manual check off it' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.SkuList = @('SPE_F1', 'EXCHANGESTANDARD'); $c.HasCpcEnterprise = $true; $c.ForwardingTarget = 'colleague@test.invalid'
        $rec = script:Invoke-265 $c
        $rec.Text | Should -Match 'would break the Cloud PC assignment'
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD')
        $rec.Text | Should -BeLikeExactly '*Email stays on *(Plan 1): keep that license.'
        $rec.Text | Should -Not -BeLike "*$($script:manual)*"
    }

    It 'relies on nothing where the mailbox is not needed' {
        $rec = script:Invoke-265 (script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'))
        $rec.Savings | Should -Be 76.32d
        $rec.Metadata.ContainsKey('ReliedUponSkus') | Should -BeFalse
        $rec.Text | Should -BeLikeExactly "*$($script:manual)*"
    }

    It 'relies on the plan at exactly its mailbox limit' -ForEach @(
        @{ Skus = @('SPE_F1', 'EXCHANGESTANDARD'); Bytes = '53687091200'; Relied = 'EXCHANGESTANDARD' }
        @{ Skus = @('SPE_F1', 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE'); Bytes = '53687091201'; Relied = 'EXCHANGEENTERPRISE' }
        @{ Skus = @('SPE_F1', 'EXCHANGEENTERPRISE'); Bytes = '107374182400'; Relied = 'EXCHANGEENTERPRISE' }
    ) {
        $c = script:New-F3Ctx $Skus; $c.Mailbox.'Storage Used (Byte)' = $Bytes
        $rec = script:Invoke-265 $c
        $rec.Savings | Should -Be 76.32d
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @($Relied)
    }

    It 'relies on Plan 1 for an archive it can hold' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.ArchiveSizeMB = 51200d
        $rec = script:Invoke-265 $c
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGESTANDARD')
        $rec.Savings | Should -Be 76.32d
    }

    It 'relies on Plan 2 for an archive within its first 100 GB, and holds one above it' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGEENTERPRISE'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'
        $c.ArchiveSizeMB = 102400d
        $rec = script:Invoke-265 $c
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGEENTERPRISE')
        $rec.Savings | Should -Be 76.32d
        $rec.Text | Should -Not -Match 'auto-expanding'
        $c.ArchiveSizeMB = 102400.1d
        script:Assert-Held (script:Invoke-265 $c)
    }

    # The collector reads an archive's size only where auto-expansion is off, so an auto-expanding archive has no size in
    # a real run. Owner ruling 2026-12-15: a kept Plan 2 carries the mailbox and the archive, so the downgrade books.
    It 'books where the kept Plan 2 has an auto-expanding archive, whose size is not read' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGEENTERPRISE'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'
        $c.AutoExpandingArchive = $true
        $c.ArchiveSizeMB | Should -BeNullOrEmpty
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant (script:New-F3Tenant) -Sku 'EXCHANGEENTERPRISE' | Should -BeTrue
        $rec = script:Invoke-265 $c
        $rec.Savings | Should -Be 76.32d
        @($rec.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGEENTERPRISE')
        $rec.Text | Should -BeLikeExactly '*Email stays on *(Plan 2): keep that license. The archive is auto-expanding, so its size was not read, and it stays on *(Plan 2).*'
        $rec.Text | Should -Not -BeLike "*$($script:manual)*"
        $rec.Text | Should -Not -Match 'no saving is booked'
    }

    # The controls: the same archive is held where no plan that stays can carry it, so the hold the ruling lifts is the
    # one that fires here.
    It 'still holds the same auto-expanding archive when <Name>' -ForEach @(
        @{ Name = 'no standalone plan stays'; Skus = @('SPE_F1'); Plan = $null; ArchivePlanOff = $false }
        @{ Name = 'only Plan 1 stays, which cannot carry an auto-expanding archive'; Skus = @('SPE_F1', 'EXCHANGESTANDARD'); Plan = 'EXCHANGESTANDARD'; ArchivePlanOff = $false }
        @{ Name = 'the Plan 2 archive plan is switched off'; Skus = @('SPE_F1', 'EXCHANGEENTERPRISE'); Plan = 'EXCHANGEENTERPRISE'; ArchivePlanOff = $true }
    ) {
        $c = script:New-F3Ctx $Skus; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.AutoExpandingArchive = $true
        $t = script:New-F3Tenant
        if ($ArchivePlanOff) { $t.UserDisabledPlansMap = @{ $script:upn = @('EXCHANGE_ARCHIVE') } }
        if ($Plan) { Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $t -Sku $Plan | Should -BeFalse }
        $rec = script:Invoke-265 -Ctx $c -Tenant $t
        script:Assert-Held $rec
        $rec.Text | Should -BeLike '*An archive mailbox is active.*'
        $rec.Text | Should -Not -Match 'auto-expanding, so its size was not read'
    }

    # The per-user switched-off set shows the archive as on while another license provides it, so the Plan 2's own archive
    # plan is read per license (Fable review of 2026-12-15).
    It 'holds where another license carries the archive and the Plan 2 has its own archive plan switched off, and books without that' {
        $skus = @('SPE_F1', 'EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON')
        $off = @{ EXCHANGEENTERPRISE = @('EXCHANGE_ARCHIVE') }
        $c = script:New-F3Ctx $skus $off; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.AutoExpandingArchive = $true
        $t = script:New-F3Tenant -OffTokens $off
        $t.UserDisabledPlansMap[$script:upn] | Should -BeNullOrEmpty
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $t -Sku 'EXCHANGEENTERPRISE' | Should -BeFalse
        $held = script:Invoke-265 -Ctx $c -Tenant $t
        script:Assert-Held $held
        $held.Text | Should -BeLike '*An archive mailbox is active.*'
        $control = script:New-F3Ctx $skus; $control.HasArchiveMailbox = $true; $control.ArchiveStatus = 'Active'; $control.AutoExpandingArchive = $true
        $booked = script:Invoke-265 -Ctx $control
        $booked.Savings | Should -Be 76.32d
        @($booked.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGEENTERPRISE')
    }

    # The same blind spot sat one line below, in the sized branch (Fable re-read of 2026-12-15): a sized archive is not
    # auto-expanding, so the flag is off and the size is read, which a run produces.
    It 'holds a sized archive too where the Plan 2 has its own archive plan switched off, and books without that' {
        $skus = @('SPE_F1', 'EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON')
        $off = @{ EXCHANGEENTERPRISE = @('EXCHANGE_ARCHIVE') }
        $c = script:New-F3Ctx $skus $off; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.ArchiveSizeMB = 61440d
        $t = script:New-F3Tenant -OffTokens $off
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $t -Sku 'EXCHANGEENTERPRISE' | Should -BeFalse
        script:Assert-Held (script:Invoke-265 -Ctx $c -Tenant $t)
        $control = script:New-F3Ctx $skus; $control.HasArchiveMailbox = $true; $control.ArchiveStatus = 'Active'; $control.ArchiveSizeMB = 61440d
        $booked = script:Invoke-265 -Ctx $control
        $booked.Savings | Should -Be 76.32d
        @($booked.Metadata['ReliedUponSkus']) | Should -Be @('EXCHANGEENTERPRISE')
    }

    # Decision 2: where continued coverage cannot be established, the card holds. Without the per-license map the Plan 2's
    # own archive plan cannot be shown to be on (the DLP carrier gate of the same card asks for the maps the same way).
    It 'holds the <Shape> archive where the per-license switched-off map is <Map>' -ForEach @(
        @{ Shape = 'sized'; Map = 'missing'; Set = { param($c) $c.ArchiveSizeMB = 51200d }; Break = { param($t) $t.Remove('UserLicenseOffTokensMap') } }
        @{ Shape = 'sized'; Map = 'null'; Set = { param($c) $c.ArchiveSizeMB = 51200d }; Break = { param($t) $t['UserLicenseOffTokensMap'] = $null } }
        @{ Shape = 'auto-expanding'; Map = 'missing'; Set = { param($c) $c.AutoExpandingArchive = $true }; Break = { param($t) $t.Remove('UserLicenseOffTokensMap') } }
        @{ Shape = 'auto-expanding'; Map = 'null'; Set = { param($c) $c.AutoExpandingArchive = $true }; Break = { param($t) $t['UserLicenseOffTokensMap'] = $null } }
    ) {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGEENTERPRISE'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; & $Set $c
        $with = script:New-F3Tenant
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $with -Sku 'EXCHANGEENTERPRISE' | Should -BeTrue
        (script:Invoke-265 -Ctx $c -Tenant $with).Savings | Should -Be 76.32d
        $without = script:New-F3Tenant; & $Break $without
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $without -Sku 'EXCHANGEENTERPRISE' | Should -BeFalse
        script:Assert-Held (script:Invoke-265 -Ctx $c -Tenant $without)
    }

    It 'does not count a Plan 1 whose catalogue row names the expanded archive as a Plan 2' {
        $catalogue = $script:sku.Clone()
        $catalogue['SuiteIncludes'] = $script:sku.SuiteIncludes.Clone()
        $catalogue.SuiteIncludes['EXCHANGESTANDARD'] = @('EXCHANGE_ARCHIVE')
        $t = script:New-F3Tenant; $t.SkuData = $catalogue
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'
        (Get-RetainedArchiveEntitlement -Ctx $c -Tenant $t -RetainedSkus @('EXCHANGESTANDARD') -SkuData $catalogue).State | Should -Be 'Expanded'
        Get-LoaExchangeMailboxRight -Ctx ([pscustomobject]@{ SkuList = @('EXCHANGESTANDARD'); UPN = $script:upn }) -Tenant $t | Should -Be 'Entitled'
        $c.AutoExpandingArchive = $true
        Test-LoaPlanHoldsMailbox -Ctx $c -Tenant $t -Sku 'EXCHANGESTANDARD' | Should -BeFalse
        script:Assert-Held (script:Invoke-265 -Ctx $c -Tenant $t)
    }

    It 'says the archive stays on the Plan 2 on the Cloud PC card and on a booked guest card whose Plan 2 carries the right' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGEENTERPRISE'); $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.AutoExpandingArchive = $true
        $c.SkuList = @($c.SkuList | Where-Object { $_ -ne 'E3_VDA_only' }); $c.HasCpcEnterprise = $true
        $cpc = script:Invoke-265 $c
        $cpc.Text | Should -Match 'would break the Cloud PC assignment'
        $cpc.Text | Should -BeLikeExactly '*Email stays on *(Plan 2): keep that license. The archive is auto-expanding, so its size was not read, and it stays on *(Plan 2).'
        $c.SkuList = @($c.SkuList) + 'E3_VDA_only'; $c.HasCpcEnterprise = $false
        $guest = [Recommendation]::new(); $guest.Tag = 'GUEST_REVIEW'; $guest.Savings = 0
        $guest.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@('SPE_F1')
        $rec = script:Invoke-265 -Ctx $c -Prior @{ GUEST_REVIEW = @($guest) }
        $rec.Savings | Should -Be 76.32d
        $rec.Text | Should -BeLikeExactly '*The mailbox and the Exchange data loss prevention right stay on *(Plan 2): keep that license. The archive is auto-expanding, so its size was not read, and it stays on *(Plan 2).*'
    }

    It 'holds, and records the plan as held, when <Name>' -ForEach @(
        @{ Name = 'the Plan 1 mailbox plan is switched off'; Tenant = @{ OffTokens = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } } }
        @{ Name = 'an earlier card claims the Plan 1'; Prior = 'DUPLICATE' }
        @{ Name = 'a legacy protocol move is booked'; Prior = 'LEGACY_SERVICE' }
        @{ Name = 'the mailbox type was not read'; Set = { param($c) $c.MailboxType = '' } }
        @{ Name = 'the mailbox is not a user mailbox'; Set = { param($c) $c.MailboxType = 'SharedMailbox' } }
        @{ Name = 'the mail is one byte over what Plan 1 holds'; Set = { param($c) $c.Mailbox.'Storage Used (Byte)' = '53687091201' } }
        @{ Name = 'the stored mail size was not read'; Set = { param($c) $c.Mailbox = $null } }
        @{ Name = 'the archive size was not read'; Set = { param($c) $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' } }
        @{ Name = 'the archive is larger than Plan 1 holds'; Set = { param($c) $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active'; $c.ArchiveSizeMB = 51200.1d } }
        @{ Name = 'the archive is auto-expanding, and so has no size'; Set = { param($c) $c.AutoExpandingArchive = $true } }
        @{ Name = 'the archive sits beside an on-premises mailbox'; Set = { param($c) $c.HasCrossPremisesArchive = $true; $c.ArchiveSizeMB = 10d } }
        @{ Name = 'the Exchange sweep did not connect'; Tenant = @{ ExoConnected = $false } }
    ) {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.ForwardingTarget = 'colleague@test.invalid'
        if ($Set) { & $Set $c }
        $t = if ($Tenant) { script:New-F3Tenant @Tenant } else { script:New-F3Tenant }
        $prior = if ($Prior) { script:New-Claim $Prior $(if ($Prior -eq 'DUPLICATE') { @('EXCHANGESTANDARD') }) } else { @{} }
        $rec = script:Invoke-265 -Ctx $c -Tenant $t -Prior $prior
        script:Assert-Held $rec
        @($rec.Metadata['MailboxHeldSkus']) | Should -Be @('EXCHANGESTANDARD')
        $rec.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
    }
}

Describe 'Cards 265, 275 and 278 together, exported and planned' {
    It 'books <Saving> once and removes no Plan 1 beside <Sku>' -ForEach @(
        @{ Sku = 'SPE_F1'; Saving = 76.32d }
        @{ Sku = 'DESKLESSPACK'; Saving = 11.40d }
    ) {
        $c = script:New-F3Ctx @($Sku, 'EXCHANGESTANDARD'); $c.Mailbox.'Storage Used (Byte)' = '209715200'; $c.MailboxSizeMB = 200
        $run = script:Get-Run $c
        (script:Get-Card $run 'F3_TO_F1').Savings | Should -Be $Saving
        $shelf = script:Get-Card $run 'EXO_SHELFWARE'
        $shelf.Savings | Should -Be 0d; $shelf.Tier | Should -Be 2; $shelf.Confidence | Should -Be 'Review'
        $shelf.Metadata['RemediationIneligible'] | Should -BeTrue
        $shelf.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $shelf.Metadata.ContainsKey('ExchangeDlpBlockedSkus') | Should -BeFalse
        $shelf.Text | Should -BeLikeExactly '*Removing this license is not proposed and no saving is booked.'
        $shelf.Text | Should -Not -Match 'data loss prevention|savings:|would otherwise|Consider whether|may no longer be needed'
        script:Get-Booked $run | Should -Be $Saving
        $run.Packaged | Should -Contain 'F3_TO_F1'
        $run.Packaged | Should -Not -Contain 'EXO_SHELFWARE'
    }

    It 'books nothing and packages nothing when the Plan 1 cannot keep the mailbox' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD') @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $c.ForwardingTarget = 'colleague@test.invalid'
        $c.Mailbox.'Storage Used (Byte)' = '209715200'; $c.MailboxSizeMB = 200
        $run = script:Get-Run $c (script:New-F3Tenant -OffTokens @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') })
        foreach ($tag in 'F3_TO_F1', 'EXO_SHELFWARE') {
            (script:Get-Card $run $tag).Savings | Should -Be 0d -Because $tag
            $run.Packaged | Should -Not -Contain $tag
        }
        script:Get-Booked $run | Should -Be 0d
    }

    It 'leaves both cards booking where the mailbox is not needed' {
        $run = script:Get-Run (script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'))
        (script:Get-Card $run 'F3_TO_F1').Savings | Should -Be 76.32d
        (script:Get-Card $run 'EXO_SHELFWARE').Savings | Should -Be 42d
        script:Get-Booked $run | Should -Be 118.32d
    }

    It 'says nothing of zero email on the card that keeps the plan when no row was read' {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD'); $c.Email = $null
        $run = script:Get-Run $c
        $shelf = script:Get-Card $run 'EXO_SHELFWARE'
        $shelf.Savings | Should -Be 0d
        $shelf.Text | Should -Not -Match 'zero email activity'
    }

    It 'files no downgrade for a held F3 account alone and shows no committed move' {
        $c = script:New-F3Ctx; $c.ForwardingTarget = 'colleague@test.invalid'
        $run = script:Get-Run $c
        "$($run.Row.'Remediation Ineligible Tags')" | Should -Match 'F3_TO_F1'
        $run.Packaged | Should -Not -Contain 'F3_TO_F1'
        script:Get-Booked $run | Should -Be 0d
        ConvertTo-StableDecimal $run.Plan.TargetLicense.CommittedAnnualEUR | Should -Be 0d
    }

    It 'does not fold a <Name> Plan 1 into Business Standard' -ForEach @(
        @{ Name = 'kept'; Off = @{} }
        @{ Name = 'held'; Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } }
    ) {
        $c = script:New-F3Ctx @('SPE_F1', 'EXCHANGESTANDARD', 'OFFICESUBSCRIPTION') $Off
        $c.ForwardingTarget = 'colleague@test.invalid'
        $t = script:New-F3Tenant -OffTokens $Off
        $t.TenantFamily = 'Business'; $t.BusinessFamilyConsumed = 10; $t.BusinessFamilyProvisioned = 10
        @(& $script:s278.Evaluate $c @{} $t | Where-Object { $_ -and $_.Text -like 'Exchange Plan 1*' }).Count | Should -Be 1 -Because 'non-vacuity: the swap is offered on this account'
        $front = script:Invoke-265 $c $t
        @(& $script:s278.Evaluate $c @{ F3_TO_F1 = @($front) } $t | Where-Object { $_ -and $_.Text -like 'Exchange Plan 1*' }).Count | Should -Be 0
    }

    It 'labels the summary line by the activity it rests on, not by an empty mailbox' {
        $run = script:Get-Run (script:New-F3Ctx)
        $summary = Build-ExecutiveSummary -UserRows @($run.Row) -SkuInventoryData @{}
        $line = @($summary | Where-Object { $_.Category -like 'F3 to F1*' })
        $line.Count | Should -BeGreaterThan 0
        $line[0].Category | Should -Be 'F3 to F1 (no email or OneDrive activity)'
        $path = Export-OptimizationSummaryText -UserRows @($run.Row) -SummaryRows $summary -SkuInventoryData @{} -OutputFolder $TestDrive -Timestamp 'F3LABEL'
        $text = Get-Content $path -Raw
        $text | Should -Match 'F3 user with no email or OneDrive activity'
        $text | Should -Not -Match 'empty mailbox'
    }
}
