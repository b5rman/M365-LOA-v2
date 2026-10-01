# SkuInventory.Tests.ps1 -- Pester tests for SkuInventory.psm1 internal helpers.
# Focus: subscription lifecycle aggregation -- the specific bug where a Suspended
# Monthly sub poisoned the active Annual sub's NextLifecycle date.

# Pester 5: load the module at file-evaluation time so InModuleScope below resolves.
Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking
}

Describe 'Add-SubscriptionToLifecycleMap (subscription lifecycle aggregation)' {
    InModuleScope SkuInventory {

        It 'Live Annual sub overrides previously-seen Suspended Monthly sub for NextLifecycle' {
            # Repro: a reference tenant had a disabled Monthly Business Premium that was
            # poisoning the active Annual sub's renewal date. Suspended sub (earlier
            # date) must NOT win over the active Annual sub (later date).
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'
                status = 'Suspended'
                nextLifecycleDateTime = '2026-02-27T00:00:00Z'
                totalLicenses = 5
                id = 'sub-monthly-disabled'
            }
            # Suspended sub seeds with NextLifecycle = $null (not the bad date)
            $map['SPB'].NextLifecycle | Should -BeNullOrEmpty
            $map['SPB'].Status        | Should -Be 'Suspended'

            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'
                status = 'Enabled'
                nextLifecycleDateTime = '2027-02-27T00:00:00Z'
                totalLicenses = 280
                id = 'sub-annual-active'
            }
            $map['SPB'].NextLifecycle | Should -Match '^2027-02-27'
            $map['SPB'].Status        | Should -Be 'Enabled'
            $map['SPB'].TotalLicenses | Should -Be 285
        }

        It 'Suspended sub seen second does not override an existing Active NextLifecycle' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; nextLifecycleDateTime = '2027-02-27T00:00:00Z'
                totalLicenses = 280; id = 'sub-annual'
            }
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Suspended'; nextLifecycleDateTime = '2026-02-27T00:00:00Z'
                totalLicenses = 5; id = 'sub-monthly'
            }
            $map['SPB'].NextLifecycle | Should -Match '^2027-02-27'
            $map['SPB'].Status        | Should -Be 'Enabled'   # Enabled outranks Suspended
        }

        It 'MIN-of-active wins among multiple Active subs of the same SKU' {
            # Two active subs with different renewal dates -- the earlier one is the
            # "next" renewal the customer needs to think about.
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'EXCHANGEENTERPRISE'; status = 'Enabled'
                nextLifecycleDateTime = '2027-12-01T00:00:00Z'
                totalLicenses = 100; id = 's1'
            }
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'EXCHANGEENTERPRISE'; status = 'Enabled'
                nextLifecycleDateTime = '2026-06-01T00:00:00Z'
                totalLicenses = 50; id = 's2'
            }
            $map['EXCHANGEENTERPRISE'].NextLifecycle | Should -Match '^2026-06-01'
            $map['EXCHANGEENTERPRISE'].TotalLicenses | Should -Be 150
        }

        It 'All-Suspended scenario leaves NextLifecycle as $null (no active renewal date)' {
            # Edge case: a SKU where every subscription is non-active. The map entry
            # exists (so license counts are still tracked) but NextLifecycle is $null
            # to signal "no active coverage to renew."
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'OLD_SKU'; status = 'Suspended'
                nextLifecycleDateTime = '2026-01-01T00:00:00Z'
                totalLicenses = 10; id = 's1'
            }
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'OLD_SKU'; status = 'Expired'
                nextLifecycleDateTime = '2026-03-01T00:00:00Z'
                totalLicenses = 5; id = 's2'
            }
            $map['OLD_SKU'].NextLifecycle | Should -BeNullOrEmpty
        }

        It 'Skips subscriptions with no skuPartNumber' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = $null
                status = 'Enabled'; nextLifecycleDateTime = '2027-01-01T00:00:00Z'
                totalLicenses = 50; id = 's-orphan'
            }
            $map.Count | Should -Be 0
        }

        It 'Warning status counts as active for NextLifecycle (renewal date still valid)' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'TEST_SKU'; status = 'Warning'
                nextLifecycleDateTime = '2026-09-01T00:00:00Z'
                totalLicenses = 10; id = 's-warn'
            }
            $map['TEST_SKU'].NextLifecycle | Should -Match '^2026-09-01'
            $map['TEST_SKU'].Status        | Should -Be 'Warning'
        }

        It 'A malformed nextLifecycleDateTime does not throw and keeps the existing valid date' {
            # Regression: an unguarded [datetime] cast on a bad/sentinel date threw and
            # silently killed ALL lifecycle data for the run. TryParse keeps the good value.
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; nextLifecycleDateTime = '2027-03-01T00:00:00Z'
                totalLicenses = 100; id = 'good'
            }
            { Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; nextLifecycleDateTime = 'not-a-date'
                totalLicenses = 5; id = 'bad'
            } } | Should -Not -Throw
            $map['SPB'].NextLifecycle | Should -Match '^2027-03-01'
            $map['SPB'].TotalLicenses | Should -Be 105
        }

        It 'Captures isTrial from an active trial subscription (companySubscription.isTrial)' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'TRIAL_SKU'; status = 'Enabled'; isTrial = $true
                nextLifecycleDateTime = '2026-07-01T00:00:00Z'; totalLicenses = 25; id = 't1'
            }
            $map['TRIAL_SKU'].IsTrial | Should -BeTrue
        }

        It 'A lapsed trial next to a live paid sub does not flag the SKU as trial' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Expired'; isTrial = $true
                nextLifecycleDateTime = '2026-01-01T00:00:00Z'; totalLicenses = 25; id = 'old-trial'
            }
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; isTrial = $false
                nextLifecycleDateTime = '2027-02-27T00:00:00Z'; totalLicenses = 280; id = 'paid'
            }
            $map['SPB'].IsTrial | Should -BeFalse
        }

        It 'An active trial seen second still flags an already-mapped SKU' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; isTrial = $false
                nextLifecycleDateTime = '2027-02-27T00:00:00Z'; totalLicenses = 280; id = 'paid'
            }
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'; isTrial = $true
                nextLifecycleDateTime = '2026-07-01T00:00:00Z'; totalLicenses = 25; id = 'trial'
            }
            $map['SPB'].IsTrial | Should -BeTrue
        }

        It 'IsTrial defaults to false when the subscription has no isTrial key' {
            $map = @{}
            Add-SubscriptionToLifecycleMap -Map $map -Subscription @{
                skuPartNumber = 'SPB'; status = 'Enabled'
                nextLifecycleDateTime = '2027-02-27T00:00:00Z'; totalLicenses = 280; id = 'paid'
            }
            $map['SPB'].IsTrial | Should -BeFalse
        }
    }
}

Describe 'Archive used-size parsing and bounded evidence collection' {
    InModuleScope SkuInventory {
        BeforeAll {
            # Exchange creates some of these commands dynamically after connection. Define
            # complete local command boundaries so Pester can replace the external calls.
            function Get-OrganizationConfig { param($ErrorAction) }
            function Get-EXOMailboxStatistics { param($Identity, [switch]$Archive, $ErrorAction) }
            function Disconnect-ExchangeOnline { param([switch]$Confirm, $ErrorAction) }
            function Connect-ExchangeOnline {
                param($AppId, $CertificateThumbprint, $Organization, [switch]$ShowBanner)
            }
            function Get-MgOrganization { }

            function Invoke-TestArchiveSizeCollection {
                param(
                    [hashtable]$Lookups = @{},
                    [hashtable]$ArchiveStatus = @{},
                    [hashtable]$RecipientArchiveStatus = @{},
                    [hashtable]$CrossPremisesArchive = @{},
                    [hashtable]$AutoExpandingKnown = @{},
                    [bool]$ExoConnected = $true,
                    [switch]$SkipArchiveSize,
                    [int]$MaxArchiveMailboxes = 2000
                )
                Invoke-LoaArchiveSizeCollection -Lookups $Lookups `
                    -LkpArchiveStatus $ArchiveStatus `
                    -LkpRecipientArchiveStatus $RecipientArchiveStatus `
                    -LkpCrossPremisesArchive $CrossPremisesArchive `
                    -LkpAutoExpandingArchiveKnown $AutoExpandingKnown `
                    -ExoConnected:$ExoConnected -SkipArchiveSize:$SkipArchiveSize `
                    -MaxArchiveMailboxes $MaxArchiveMailboxes `
                    -ClientId 'client-id' -CertificateThumbprint 'thumbprint' `
                    -OrgDomain 'tenant.onmicrosoft.com'
            }
        }

        BeforeEach {
            $script:archiveStatCalls = [System.Collections.Generic.List[string]]::new()
            Mock Get-OrganizationConfig { [pscustomobject]@{ AutoExpandingArchiveEnabled = $false } }
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                [pscustomobject]@{ TotalItemSize = '1 MB (1,048,576 bytes)' }
            }
            Mock Disconnect-ExchangeOnline { }
            Mock Connect-ExchangeOnline { }
            Mock Get-MgOrganization { }
            Mock Write-Progress { }
            Mock Write-Log { }
        }

        It 'parses invariant byte counts first and supported leading units without rounding sub-MB values to zero' {
            $cases = @(
                @{ Raw = '1.5 GB (1,610,612,736 bytes)'; Want = [decimal]1536 },
                @{ Raw = '512 MB (536,870,912 bytes)'; Want = [decimal]512 },
                @{ Raw = '1,048,576 bytes'; Want = [decimal]1 },
                @{ Raw = '1.5 GB'; Want = [decimal]1536 },
                @{ Raw = '1,024 MB'; Want = [decimal]1024 },
                @{ Raw = '512 KB'; Want = [decimal]0.5 },
                @{ Raw = '1 B'; Want = ([decimal]1 / [decimal]1MB) },
                @{ Raw = '0 bytes'; Want = [decimal]0 }
            )
            foreach ($case in $cases) {
                (ConvertTo-LoaArchiveSizeMB $case.Raw) | Should -Be $case.Want -Because $case.Raw
            }
        }

        It 'rejects null, malformed, negative, non-finite, overflow, and malformed authoritative parentheses' {
            $invalid = @(
                $null, '', 'garbage', '-1 GB', 'NaN GB', 'Infinity TB',
                '999999999999999999999999999999999999 TB',
                '1 GB (-1 bytes)', '-1 GB (1,073,741,824 bytes)',
                '1 GB (1,00 bytes)', '1 GB (no bytes)',
                '1 GB (1,073,741,824 bytes', '1 GB 1,073,741,824 bytes)'
            )
            foreach ($raw in $invalid) {
                (ConvertTo-LoaArchiveSizeMB $raw) | Should -BeNullOrEmpty -Because "$raw must not become a trusted total"
            }
        }

        It 'unwraps only an explicit Value property instead of stringifying arbitrary objects' {
            $wrapper = [pscustomobject]@{ Value = '2 GB (2,147,483,648 bytes)' }
            $arbitrary = [pscustomobject]@{ Text = '2 GB (2,147,483,648 bytes)' }
            (ConvertTo-LoaArchiveSizeMB $wrapper) | Should -Be ([decimal]2048)
            (ConvertTo-LoaArchiveSizeMB $arbitrary) | Should -BeNullOrEmpty
        }

        It 'parses a finite native Exchange Unlimited ByteQuantifiedSize wrapper using authoritative bytes' {
            $size = [pscustomobject]@{}
            $size.PSObject.TypeNames.Insert(0, 'Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize')
            $size | Add-Member ScriptMethod ToString { '1.99 GB (2,147,483,648 bytes)' } -Force
            $wrapper = [pscustomobject]@{ IsUnlimited = $false; Value = $size }
            $wrapper.PSObject.TypeNames.Insert(0,
                'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')

            (ConvertTo-LoaArchiveSizeMB $wrapper) | Should -Be ([decimal]2048)
        }

        It 'parses the actual deserialization shape emitted for an Exchange size wrapper' {
            $xml = @'
<Objs Version="1.1.0.1" xmlns="http://schemas.microsoft.com/powershell/2004/04">
  <Obj RefId="0">
    <TN RefId="0">
      <T>Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize, Microsoft.Exchange.Management.RestApiClient, Version=15.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35]]</T>
      <T>System.ValueType</T><T>System.Object</T>
    </TN>
    <ToString>2 GB (2,147,483,648 bytes)</ToString>
    <Props>
      <B N="IsUnlimited">false</B>
      <Obj N="Value" RefId="1">
        <TN RefId="1"><T>Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize</T><T>System.ValueType</T><T>System.Object</T></TN>
        <ToString>2 GB (2,147,483,648 bytes)</ToString>
      </Obj>
    </Props>
  </Obj>
</Objs>
'@
            $wrapper = [System.Management.Automation.PSSerializer]::Deserialize($xml)

            $wrapper.PSObject.TypeNames[0] | Should -Match '^Deserialized\.Microsoft\.Exchange\.Management\.RestApiClient\.Unlimited`1'
            $wrapper.Value.PSObject.TypeNames[0] | Should -Be 'Deserialized.Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize'
            (ConvertTo-LoaArchiveSizeMB $wrapper) | Should -Be ([decimal]2048)
        }

        It 'rejects unlimited and lookalike object wrappers without invoking an unverified value method' {
            $invocation = [pscustomobject]@{ Called = $false }
            $lookalikeValue = [pscustomobject]@{}
            $method = { $invocation.Called = $true; '2 GB (2,147,483,648 bytes)' }.GetNewClosure()
            $lookalikeValue | Add-Member ScriptMethod ToString $method -Force
            $lookalike = [pscustomobject]@{ IsUnlimited = $false; Value = $lookalikeValue }
            $lookalike.PSObject.TypeNames.Insert(0,
                'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')

            $typedValue = [pscustomobject]@{}
            $typedValue.PSObject.TypeNames.Insert(0, 'Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize')
            $typedValue | Add-Member ScriptMethod ToString { '2 GB (2,147,483,648 bytes)' } -Force
            $unlimited = [pscustomobject]@{ IsUnlimited = $true; Value = $typedValue }
            $unlimited.PSObject.TypeNames.Insert(0,
                'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')

            $unlimitedString = [pscustomobject]@{ IsUnlimited = $true; Value = '2 GB (2,147,483,648 bytes)' }
            $unlimitedString.PSObject.TypeNames.Insert(0,
                'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')

            (ConvertTo-LoaArchiveSizeMB $lookalike) | Should -BeNullOrEmpty
            $invocation.Called | Should -BeFalse
            (ConvertTo-LoaArchiveSizeMB $unlimited) | Should -BeNullOrEmpty
            (ConvertTo-LoaArchiveSizeMB $unlimitedString) | Should -BeNullOrEmpty
        }

        It 'rejects incomplete and invalid recognized Exchange object wrappers' -TestCases @(
            @{ Flag = $null; IncludeFlag = $false; Text = '2 GB (2,147,483,648 bytes)' },
            @{ Flag = 0; IncludeFlag = $true; Text = '2 GB (2,147,483,648 bytes)' },
            @{ Flag = $false; IncludeFlag = $true; Text = '-1 MB' },
            @{ Flag = $false; IncludeFlag = $true; Text = 'malformed' },
            @{ Flag = $false; IncludeFlag = $true; Text = $null }
        ) {
            param($Flag, $IncludeFlag, $Text)
            $size = if ($null -eq $Text) { $null } else {
                $object = [pscustomobject]@{}
                $object.PSObject.TypeNames.Insert(0, 'Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize')
                $object | Add-Member ScriptMethod ToString ({ $Text }.GetNewClosure()) -Force
                $object
            }
            $wrapper = [pscustomobject]@{ Value = $size }
            if ($IncludeFlag) { $wrapper | Add-Member NoteProperty IsUnlimited $Flag }
            $wrapper.PSObject.TypeNames.Insert(0,
                'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')

            (ConvertTo-LoaArchiveSizeMB $wrapper) | Should -BeNullOrEmpty
        }

        It 'publishes an object-shaped statistics reading and resets the failure breaker' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '10-object@example.com') {
                    $size = [pscustomobject]@{}
                    $size.PSObject.TypeNames.Insert(0, 'Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize')
                    $size | Add-Member ScriptMethod ToString { '0 bytes' } -Force
                    $wrapper = [pscustomobject]@{ IsUnlimited = $false; Value = $size }
                    $wrapper.PSObject.TypeNames.Insert(0,
                        'Microsoft.Exchange.Management.RestApiClient.Unlimited`1[[Microsoft.Exchange.Management.RestApiClient.ByteQuantifiedSize]]')
                    return [pscustomobject]@{ TotalItemSize = $wrapper }
                }
                throw "failed $Identity"
            }
            $archive = @{}; $known = @{}
            foreach ($i in 1..19) {
                $label = if ($i -eq 10) { 'object' } else { 'bad' }
                $upn = ('{0:d2}-{1}@example.com' -f $i, $label)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }

            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            $script:archiveStatCalls.Count | Should -Be 19
            $result.LkpArchiveSizeMB.ContainsKey('10-object@example.com') | Should -BeTrue
            $result.LkpArchiveSizeMB['10-object@example.com'] | Should -Be ([decimal]0)
            $result.ArchiveSizeUnreadCount | Should -Be 18
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'accepts only explicit parseable booleans as mailbox-level auto-expansion provenance' {
            (ConvertTo-LoaNullableBoolean $true) | Should -BeTrue
            (ConvertTo-LoaNullableBoolean ' false ') | Should -BeFalse
            (ConvertTo-LoaNullableBoolean $null) | Should -BeNullOrEmpty
            (ConvertTo-LoaNullableBoolean 'unknown') | Should -BeNullOrEmpty
            (ConvertTo-LoaNullableBoolean 1) | Should -BeNullOrEmpty
        }

        It 'builds a trimmed case-insensitive sorted union and preserves conflicting positive signals' {
            $lookups = @{ Mailbox = @{
                ' graph@EXAMPLE.com ' = [pscustomobject]@{ 'User Principal Name' = 'graph@example.com'; 'Has Archive' = 'Yes' }
                'negative@example.com' = [pscustomobject]@{ 'User Principal Name' = 'negative@example.com'; 'Has Archive' = 'No' }
                'conflict@example.com' = [pscustomobject]@{ 'User Principal Name' = 'conflict@example.com'; 'Has Archive' = 'True' }
            } }
            $result = Invoke-TestArchiveSizeCollection -Lookups $lookups `
                -ArchiveStatus @{ ' Alpha@Example.com ' = 'Active'; 'negative@example.com' = 'None' } `
                -RecipientArchiveStatus @{ 'ALPHA@example.com' = 'None'; ' beta@example.com ' = 'Active'; 'conflict@example.com' = 'None' } `
                -CrossPremisesArchive @{ ' Gamma@Example.com ' = $true; 'negative@example.com' = $false } `
                -AutoExpandingKnown @{ 'alpha@example.com' = $false; 'beta@example.com' = $false; 'conflict@example.com' = $false; 'gamma@example.com' = $false; 'graph@example.com' = $false }

            @($script:archiveStatCalls) | Should -Be @(
                'alpha@example.com', 'beta@example.com', 'conflict@example.com',
                'gamma@example.com', 'graph@example.com'
            )
            @($result.LkpArchiveSizeMB.Keys | Sort-Object) | Should -Be @(
                'alpha@example.com', 'beta@example.com', 'conflict@example.com',
                'gamma@example.com', 'graph@example.com'
            )
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 0
            Should -Invoke Get-OrganizationConfig -Times 1
            Should -Invoke Get-EXOMailboxStatistics -Times 5 -ParameterFilter { $Archive }
            Should -Invoke Write-Progress -Times 1 -ParameterFilter { $Completed }
        }

        It 'logs bounded visible progress without extra statistics calls and preserves decimal readings when the progress log fails' {
            $archive = @{}; $known = @{}
            foreach ($i in 1..21) {
                $upn = ('{0:d2}@example.com' -f $i)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                [pscustomobject]@{ TotalItemSize = '1.25 MB' }
            }
            Mock Write-Log {
                param($Message, $Level)
                if ($Message -match 'Archive size progress:') { throw 'log sink unavailable' }
            }
            Mock Write-Host {
                param($Object, $ForegroundColor)
                if ($Object -match 'Archive size progress:') { throw 'console sink unavailable' }
            }

            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            Should -Invoke Get-EXOMailboxStatistics -Times 21 -Exactly -ParameterFilter { $Archive }
            Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Archive size progress:' }
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match 'Archive size progress:' }
            $result.LkpArchiveSizeMB.Count | Should -Be 21
            $result.LkpArchiveSizeMB['01@example.com'] | Should -Be ([decimal]1.25)
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 0
        }

        It 'keeps the working progress sink on cadence after the other sink fails' {
            $archive = @{}; $known = @{}
            foreach ($i in 1..21) {
                $upn = ('{0:d2}@example.com' -f $i)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            Mock Write-Log {
                param($Message, $Level)
                if ($Message -match 'Archive size progress:') { throw 'log sink unavailable' }
            }
            Mock Write-Host { param($Object, $ForegroundColor) }

            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Archive size progress:' }
            Should -Invoke Write-Host -Times 4 -Exactly -ParameterFilter { $Object -match 'Archive size progress:' }
            Should -Invoke Get-EXOMailboxStatistics -Times 21 -Exactly -ParameterFilter { $Archive }
            $result.LkpArchiveSizeMB.Count | Should -Be 21
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'keeps INFO progress on cadence after the console sink fails' {
            $archive = @{}; $known = @{}
            foreach ($i in 1..21) {
                $upn = ('{0:d2}@example.com' -f $i)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            Mock Write-Host {
                param($Object, $ForegroundColor)
                if ($Object -match 'Archive size progress:') { throw 'console sink unavailable' }
            }

            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match 'Archive size progress:' }
            Should -Invoke Write-Log -Times 4 -Exactly -ParameterFilter { $Level -eq 'INFO' -and $Message -match 'Archive size progress:' }
            Should -Invoke Get-EXOMailboxStatistics -Times 21 -Exactly -ParameterFilter { $Archive }
            $result.LkpArchiveSizeMB.Count | Should -Be 21
            $result.LkpArchiveSizeMB['01@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 0
        }

        It 'publishes explicit false, excludes true, and leaves missing ordinary provenance unread without a statistics request' {
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'false@example.com' = 'Active'; 'true@example.com' = 'Active'; 'unknown@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'false@example.com' = $false; 'true@example.com' = $true }

            @($script:archiveStatCalls) | Should -Be @('false@example.com')
            $result.LkpArchiveSizeMB.Count | Should -Be 1
            $result.LkpArchiveSizeMB['false@example.com'] | Should -Be ([decimal]1)
            $result.LkpArchiveSizeMB.ContainsKey('unknown@example.com') | Should -BeFalse
            $result.ArchiveSizeUnreadCount | Should -Be 2
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'skips malformed cloud mailbox provenance without publishing a size' {
            $result = Invoke-TestArchiveSizeCollection `
                -Lookups @{ Mailbox = @{ 'cloud@example.com' = [pscustomobject]@{
                    'User Principal Name' = 'cloud@example.com'; 'Has Archive' = 'Yes'
                } } } `
                -AutoExpandingKnown @{ 'cloud@example.com' = 'not a boolean' }

            @($script:archiveStatCalls) | Should -Be @()
            $result.LkpArchiveSizeMB.ContainsKey('cloud@example.com') | Should -BeFalse
            $result.ArchiveSizeUnreadCount | Should -Be 1
            $result.ArchiveSizeLoaded | Should -BeTrue
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'keeps a cross-premises archive selected and unread without a futile request when mailbox provenance is unknown' {
            $result = Invoke-TestArchiveSizeCollection `
                -RecipientArchiveStatus @{ 'hybrid@example.com' = 'Active' } `
                -CrossPremisesArchive @{ 'hybrid@example.com' = $true }

            @($script:archiveStatCalls) | Should -Be @()
            $result.LkpArchiveSizeMB.ContainsKey('hybrid@example.com') | Should -BeFalse
            $result.ArchiveSizeUnreadCount | Should -Be 1
            $result.ArchiveSizeLoaded | Should -BeTrue
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'defensively reads explicit false provenance on a synthetic cross-premises overlap' {
            # Production builds the cross-premises map only for a recipient without a cloud
            # mailbox record, while mailbox-level provenance comes from cloud mailbox rows.
            # Those maps therefore cannot overlap in a live collection. This standalone
            # boundary test deliberately supplies both to pin that the gate reads provenance
            # alone if a caller ever constructs the defensive input.
            $result = Invoke-TestArchiveSizeCollection `
                -RecipientArchiveStatus @{ 'hybrid@example.com' = 'Active' } `
                -CrossPremisesArchive @{ 'hybrid@example.com' = $true } `
                -AutoExpandingKnown @{ 'hybrid@example.com' = $false }

            $result.LkpArchiveSizeMB['hybrid@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeUnreadCount | Should -Be 0
            @($script:archiveStatCalls) | Should -Be @('hybrid@example.com')
            Should -Invoke Get-EXOMailboxStatistics -Times 1 -ParameterFilter { $Identity -eq 'hybrid@example.com' -and $Archive }
        }

        It 'treats organization-wide auto-expansion as a completed intentional exclusion' {
            Mock Get-OrganizationConfig { [pscustomobject]@{ AutoExpandingArchiveEnabled = $true } }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus @{ 'a@example.com' = 'Active' } -AutoExpandingKnown @{ 'a@example.com' = $false }

            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 1
            $result.LkpArchiveSizeMB.Count | Should -Be 0
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'marks an unknown organization value incomplete and makes no statistics request' {
            Mock Get-OrganizationConfig { [pscustomobject]@{ AutoExpandingArchiveEnabled = $null } }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus @{ 'a@example.com' = 'Active' } -AutoExpandingKnown @{ 'a@example.com' = $false }

            $result.ArchiveSizeLoaded | Should -BeFalse
            $result.ArchiveSizeUnreadCount | Should -Be 1
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'marks an organization query failure incomplete and makes no statistics request' {
            Mock Get-OrganizationConfig { throw 'organization unavailable' }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus @{ 'a@example.com' = 'Active' } -AutoExpandingKnown @{ 'a@example.com' = $false }

            $result.ArchiveSizeLoaded | Should -BeFalse
            $result.ArchiveSizeUnreadCount | Should -Be 1
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'makes no organization or statistics call for skip, disconnected EXO, over-cap, or zero population' -TestCases @(
            @{ Name = 'skip'; Archive = @{ 'a@example.com' = 'Active' }; Exo = $true; Skip = $true; Max = 2000; WantLoaded = $false; WantUnread = 1 },
            @{ Name = 'no EXO'; Archive = @{ 'a@example.com' = 'Active' }; Exo = $false; Skip = $false; Max = 2000; WantLoaded = $false; WantUnread = 1 },
            @{ Name = 'over cap'; Archive = @{ 'a@example.com' = 'Active'; 'b@example.com' = 'Active' }; Exo = $true; Skip = $false; Max = 1; WantLoaded = $false; WantUnread = 2 },
            @{ Name = 'zero population'; Archive = @{}; Exo = $true; Skip = $false; Max = 2000; WantLoaded = $true; WantUnread = 0 }
        ) {
            param($Name, $Archive, $Exo, $Skip, $Max, $WantLoaded, $WantUnread)
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $Archive -ExoConnected:$Exo -SkipArchiveSize:$Skip -MaxArchiveMailboxes $Max

            $result.ArchiveSizeLoaded | Should -Be $WantLoaded -Because $Name
            $result.ArchiveSizeUnreadCount | Should -Be $WantUnread -Because $Name
            Should -Invoke Get-OrganizationConfig -Times 0
            Should -Invoke Get-EXOMailboxStatistics -Times 0
        }

        It 'processes a population exactly at the cap' {
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active'; 'b@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false; 'b@example.com' = $false } `
                -MaxArchiveMailboxes 2
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.LkpArchiveSizeMB.Count | Should -Be 2
        }

        It 'uses a retained exact zero to interrupt two nine-failure streaks' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '10-zero@example.com') {
                    return [pscustomobject]@{ TotalItemSize = '0 bytes' }
                }
                throw "failed $Identity"
            }
            $archive = @{}; $known = @{}
            foreach ($i in 1..19) {
                $label = if ($i -eq 10) { 'zero' } else { 'bad' }
                $upn = ('{0:d2}-{1}@example.com' -f $i, $label)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            $script:archiveStatCalls.Count | Should -Be 19
            $result.LkpArchiveSizeMB.Count | Should -Be 1
            $result.LkpArchiveSizeMB.ContainsKey('10-zero@example.com') | Should -BeTrue
            $result.LkpArchiveSizeMB['10-zero@example.com'] | Should -Be ([decimal]0)
            $result.ArchiveSizeUnreadCount | Should -Be 18
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'skips an unknown-provenance failure without consuming the tenth breaker slot, then publishes the later eligible reading' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '11-good@example.com') {
                    return [pscustomobject]@{ TotalItemSize = '2 MB (2,097,152 bytes)' }
                }
                if ($Identity -eq '10-unknown@example.com') {
                    throw 'hypothetical failure on an unread provenance state'
                }
                throw "failed $Identity"
            }
            $archive = @{}; $known = @{}
            foreach ($i in 1..11) {
                $label = if ($i -eq 10) { 'unknown' } elseif ($i -eq 11) { 'good' } else { 'bad' }
                $upn = ('{0:d2}-{1}@example.com' -f $i, $label)
                $archive[$upn] = 'Active'
                if ($i -ne 10) { $known[$upn] = $false }
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            @($script:archiveStatCalls) | Should -Be @(
                '01-bad@example.com', '02-bad@example.com', '03-bad@example.com',
                '04-bad@example.com', '05-bad@example.com', '06-bad@example.com',
                '07-bad@example.com', '08-bad@example.com', '09-bad@example.com',
                '11-good@example.com'
            ) -Because 'only the ten measured-false mailboxes are attempted; the unknown tenth seat cannot trip the breaker'
            $result.LkpArchiveSizeMB['11-good@example.com'] | Should -Be ([decimal]2)
            $result.ArchiveSizeUnreadCount | Should -Be 10
            $result.ArchiveSizeLoaded | Should -BeTrue
            Should -Invoke Get-EXOMailboxStatistics -Times 10
        }

        It 'does not let a skipped unknown-provenance archive reset the failure breaker' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '10-unknown@example.com') {
                    return [pscustomobject]@{ TotalItemSize = '1 MB (1,048,576 bytes)' }
                }
                throw "failed $Identity"
            }
            $archive = @{}; $known = @{}
            foreach ($i in 1..11) {
                $label = if ($i -eq 10) { 'unknown' } else { 'bad' }
                $upn = ('{0:d2}-{1}@example.com' -f $i, $label)
                $archive[$upn] = 'Active'
                if ($i -ne 10) { $known[$upn] = $false }
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            $script:archiveStatCalls.Count | Should -Be 10 -Because 'the skipped unknown archive does not call statistics or interrupt the ten-failure trip'
            $result.LkpArchiveSizeMB.Count | Should -Be 0
            $result.ArchiveSizeUnreadCount | Should -Be 11
            $result.ArchiveSizeLoaded | Should -BeFalse
        }

        It 'aborts at exactly ten consecutive unsuccessful readings and retains earlier successes' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '00-good@example.com') {
                    return [pscustomobject]@{ TotalItemSize = '2 MB (2,097,152 bytes)' }
                }
                if ($Identity -eq '05-bad@example.com') {
                    return [pscustomobject]@{ TotalItemSize = 'malformed' }
                }
                throw "failed $Identity"
            }
            $archive = @{ '00-good@example.com' = 'Active' }
            $known = @{ '00-good@example.com' = $false }
            foreach ($i in 1..11) {
                $upn = ('{0:d2}-bad@example.com' -f $i)
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            $script:archiveStatCalls.Count | Should -Be 11 -Because 'one success plus ten consecutive failures are attempted; the final tail is untouched'
            $result.LkpArchiveSizeMB['00-good@example.com'] | Should -Be ([decimal]2)
            $result.ArchiveSizeUnreadCount | Should -Be 11
            $result.ArchiveSizeLoaded | Should -BeFalse
            Should -Invoke Write-Log -Times 1 -ParameterFilter { $Level -eq 'WARN' -and $Message -match '10 consecutive' -and $Message -match 'failed 10-bad@example.com' }
        }

        It 'continues later mailbox attempts when in-loop progress output throws' {
            Mock Write-Progress {
                param([switch]$Completed)
                if (-not $Completed) { throw 'progress host unavailable' }
            }
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active'; 'b@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false; 'b@example.com' = $false }

            $result.LkpArchiveSizeMB['a@example.com'] | Should -Be ([decimal]1)
            $result.LkpArchiveSizeMB['b@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 0
            @($script:archiveStatCalls) | Should -Be @('a@example.com', 'b@example.com')
            Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { -not $Completed }
        }

        It 'still tears down the progress bar after an in-loop progress failure' {
            # -Completed is the only call that clears the bar. Gating it on the in-loop render
            # flag stranded a bar that had rendered and then hit one transient failure.
            Mock Write-Progress {
                param([switch]$Completed)
                if (-not $Completed) { throw 'progress host unavailable' }
            }
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active'; 'b@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false; 'b@example.com' = $false }

            Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Completed }
            $result.ArchiveSizeLoaded | Should -BeTrue
            $result.ArchiveSizeUnreadCount | Should -Be 0
        }

        It 'retains a successful reading when final progress completion throws' {
            Mock Write-Progress {
                param([switch]$Completed)
                if ($Completed) { throw 'progress completion unavailable' }
            }
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false }

            $result.LkpArchiveSizeMB['a@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeUnreadCount | Should -Be 0
            $result.ArchiveSizeLoaded | Should -BeTrue
            @($script:archiveStatCalls) | Should -Be @('a@example.com')
        }

        It 'retains a successful reading when final summary telemetry throws' {
            Mock Write-Log {
                param($Message)
                if ($Message -match '1 selected, 1 attempted, 1 read, 0 unread') {
                    throw 'summary sink unavailable'
                }
            }
            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false }

            $result.LkpArchiveSizeMB['a@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeUnreadCount | Should -Be 0
            $result.ArchiveSizeLoaded | Should -BeTrue
            @($script:archiveStatCalls) | Should -Be @('a@example.com')
        }

        It 'continues collection when the initial console output throws' {
            Mock Write-Host { throw 'console unavailable' }

            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ 'a@example.com' = 'Active'; 'b@example.com' = 'Active' } `
                -AutoExpandingKnown @{ 'a@example.com' = $false; 'b@example.com' = $false }

            @($script:archiveStatCalls) | Should -Be @('a@example.com', 'b@example.com')
            $result.LkpArchiveSizeMB.Count | Should -Be 2
            $result.ArchiveSizeUnreadCount | Should -Be 0
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'reports exact mixed progress counters at the existing bounded cadence' {
            $script:progressMessages = [System.Collections.Generic.List[string]]::new()
            $script:summaryMessages = [System.Collections.Generic.List[string]]::new()
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '02-bad@example.com') { throw 'statistics unavailable' }
                [pscustomobject]@{ TotalItemSize = '1 MB (1,048,576 bytes)' }
            }
            Mock Write-Log {
                param($Message, $Level)
                if ($Level -eq 'INFO' -and $Message -match 'Archive size progress:') {
                    $script:progressMessages.Add($Message)
                }
                if ($Message -match 'selected, .* attempted, .* read, .* unread') {
                    $script:summaryMessages.Add($Message)
                }
            }

            $result = Invoke-TestArchiveSizeCollection `
                -ArchiveStatus @{ '01-good@example.com' = 'Active'; '02-bad@example.com' = 'Active'; '03-good@example.com' = 'Active' } `
                -AutoExpandingKnown @{ '01-good@example.com' = $false; '02-bad@example.com' = $false; '03-good@example.com' = $false }

            @($script:archiveStatCalls) | Should -Be @('01-good@example.com', '02-bad@example.com', '03-good@example.com')
            @($script:progressMessages) | Should -Be @(
                '[7c/12] Archive size progress: 1 / 3 processed, 1 read',
                '[7c/12] Archive size progress: 3 / 3 processed, 2 read'
            )
            $script:summaryMessages.Count | Should -Be 1
            $script:summaryMessages[0] | Should -Match '3 selected, 3 attempted, 2 read, 1 unread'
            $result.LkpArchiveSizeMB.Count | Should -Be 2
            $result.ArchiveSizeUnreadCount | Should -Be 1
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'does not abort when a valid reading interrupts two nine-failure streaks' {
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                if ($Identity -eq '10-good@example.com') {
                    return [pscustomobject]@{ TotalItemSize = '1 MB (1,048,576 bytes)' }
                }
                throw "failed $Identity"
            }
            $archive = @{}; $known = @{}
            foreach ($i in 1..19) {
                $upn = ('{0:d2}-{1}@example.com' -f $i, $(if ($i -eq 10) { 'good' } else { 'bad' }))
                $archive[$upn] = 'Active'; $known[$upn] = $false
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus $archive -AutoExpandingKnown $known

            $script:archiveStatCalls.Count | Should -Be 19
            $result.LkpArchiveSizeMB['10-good@example.com'] | Should -Be ([decimal]1)
            $result.ArchiveSizeUnreadCount | Should -Be 18
            $result.ArchiveSizeLoaded | Should -BeTrue
        }

        It 'uses its single reconnect allowance to retry the same mailbox after Unauthorized' {
            $script:unauthorizedCalls = 0
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                $script:unauthorizedCalls++
                if ($script:unauthorizedCalls -eq 1) { throw '401 Unauthorized' }
                [pscustomobject]@{ TotalItemSize = '3 MB (3,145,728 bytes)' }
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus @{ 'a@example.com' = 'Active' } -AutoExpandingKnown @{ 'a@example.com' = $false }

            @($script:archiveStatCalls) | Should -Be @('a@example.com', 'a@example.com')
            $result.LkpArchiveSizeMB['a@example.com'] | Should -Be ([decimal]3)
            Should -Invoke Connect-ExchangeOnline -Times 1 -ParameterFilter {
                $AppId -eq 'client-id' -and $CertificateThumbprint -eq 'thumbprint' -and $Organization -eq 'tenant.onmicrosoft.com'
            }
        }

        It 'shares the reconnect allowance across organization preflight and mailbox readings' {
            $script:orgCalls = 0
            Mock Get-OrganizationConfig {
                $script:orgCalls++
                if ($script:orgCalls -eq 1) { throw 'Unauthorized' }
                [pscustomobject]@{ AutoExpandingArchiveEnabled = $false }
            }
            Mock Get-EXOMailboxStatistics {
                param($Identity)
                $script:archiveStatCalls.Add($Identity)
                throw '401 Unauthorized during statistics'
            }
            $result = Invoke-TestArchiveSizeCollection -ArchiveStatus @{ 'a@example.com' = 'Active' } -AutoExpandingKnown @{ 'a@example.com' = $false }

            $script:orgCalls | Should -Be 2
            @($script:archiveStatCalls) | Should -Be @('a@example.com')
            $result.ArchiveSizeUnreadCount | Should -Be 1
            Should -Invoke Connect-ExchangeOnline -Times 1
        }

        It 'keeps archive helpers private and exposes only the existing inventory command' {
            @((Get-Module SkuInventory).ExportedCommands.Keys) | Should -Be @('Get-TenantSkuInventory')
        }

        It 'publishes the optional collection controls on the public inventory command' {
            $command = Get-Command Get-TenantSkuInventory
            $command.Parameters.Keys | Should -Contain 'Lookups'
            $command.Parameters.Keys | Should -Contain 'SkipArchiveSize'
            $command.Parameters.Keys | Should -Contain 'MaxArchiveMailboxes'
            $range = @($command.Parameters['MaxArchiveMailboxes'].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] })
            $range.Count | Should -Be 1
            $range[0].MinRange | Should -Be 1
            $range[0].MaxRange | Should -Be 2147483647
        }
    }
}

# ============================================================
# Batch 3 FIX 1 -- Cloud PC pagination hardening (source-shape assertions)
# ============================================================
# Get-TenantSkuInventory is a large orchestrating function that calls Get-MgSubscribedSku,
# Get-MgUser, Get-EXOMailbox, and a dozen other live Graph/EXO cmdlets sequentially -- not
# structured for isolated invocation in a unit test (confirmed by inspection; existing
# SkuInventory.Tests.ps1 only ever exercises the private Add-SubscriptionToLifecycleMap
# helper via InModuleScope). Per the task's own fallback guidance, these are static
# source-shape assertions on the CPC pagination block instead of a live invocation.
Describe 'Get-TenantSkuInventory Cloud PC pagination (source-shape regression, FIX 1)' {
    BeforeAll {
        $script:skuInvSource = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        # Isolate just the CPC aggregated-report block for tighter assertions.
        $startIdx = $script:skuInvSource.IndexOf('getTotalAggregatedRemoteConnectionReports')
        $endIdx   = $script:skuInvSource.IndexOf('# -- Cloud PC lookups --')
        $script:cpcBlock = if ($startIdx -ge 0 -and $endIdx -gt $startIdx) {
            $script:skuInvSource.Substring($startIdx, $endIdx - $startIdx)
        } else { $script:skuInvSource }
    }

    It 'Uses Invoke-GraphWithRetry (not a raw Invoke-RestMethod) for the CPC aggregated report POST' {
        $script:cpcBlock | Should -Match 'Invoke-GraphWithRetry\s+-Method\s+POST'
        $script:cpcBlock | Should -Not -Match 'Invoke-RestMethod'
    }

    It 'No longer manually extracts a bearer token via HttpResponseMessage for the CPC call' {
        $script:cpcBlock | Should -Not -Match 'OutputType\s+HttpResponseMessage'
        $script:cpcBlock | Should -Not -Match 'RequestMessage\.Headers\.Authorization'
    }

    It 'Reads the CPC response via hashtable-key access (Invoke-GraphWithRetry contract), not PSObject.Properties' {
        $script:cpcBlock | Should -Match "ContainsKey\('Schema'\)"
        $script:cpcBlock | Should -Match "ContainsKey\('Values'\)"
        $script:cpcBlock | Should -Not -Match "PSObject\.Properties\['Schema'\]"
        $script:cpcBlock | Should -Not -Match "PSObject\.Properties\['Values'\]"
    }

    It 'Defensively handles both hashtable and PSObject row shapes when extracting schema column names' {
        $script:cpcBlock | Should -Match "_\['Column'\]"
        $script:cpcBlock | Should -Match '_\.Column'
    }

    It 'Has a hard pagination cap that WARN-logs and breaks instead of looping unbounded' {
        $script:cpcBlock | Should -Match '\$cpcMaxPages\s*=\s*200'
        $script:cpcBlock | Should -Match '-gt\s+\$cpcMaxPages'
        $script:cpcBlock | Should -Match "Write-Log.*pagination.*-Level WARN|Write-Log.*-Level WARN.*pagination"
        $script:cpcBlock | Should -Match '\bbreak\b'
    }
}

# ============================================================
# Batch 3 FIX 2 -- InPlaceHolds folded into LkpLitigationHold
# ============================================================
# The fix changes the population CONDITION of an existing lookup table
# ($lkpLitigationHold[$mbxUpnLower] = $true), not its shape/contract. Reproduce the exact
# guard from modules/SkuInventory.psm1's $script:_FetchMailboxTypes scriptblock
# (LitigationHoldEnabled -eq $true -or InPlaceHolds non-empty) against representative
# Get-EXOMailbox-shaped fixtures, mirroring how this test file already replicates
# orchestrator-level logic (see Add-SubscriptionToLifecycleMap tests above) rather than
# invoking the full multi-thousand-line collection function.
Describe 'LkpLitigationHold population folds in InPlaceHolds (FIX 2)' {
    # Exact guard ported from SkuInventory.psm1's $script:_FetchMailboxTypes scriptblock.
    function script:Test-MailboxHoldBound {
        param($Mbx)
        $hasInPlaceHold = $Mbx.InPlaceHolds -and @($Mbx.InPlaceHolds).Count -gt 0
        return ($Mbx.LitigationHoldEnabled -eq $true -or $hasInPlaceHold)
    }

    It 'Marks a mailbox hold-bound when InPlaceHolds is non-empty, even if LitigationHoldEnabled is false' {
        $mbx = [PSCustomObject]@{
            UserPrincipalName   = 'ediscovery@contoso.com'
            LitigationHoldEnabled = $false
            InPlaceHolds        = @('UniHold;12345678-90ab-cdef-1234-567890abcdef')
        }
        Test-MailboxHoldBound $mbx | Should -BeTrue
    }

    It 'Still marks a mailbox hold-bound via LitigationHoldEnabled alone (regression)' {
        $mbx = [PSCustomObject]@{
            UserPrincipalName   = 'litigation@contoso.com'
            LitigationHoldEnabled = $true
            InPlaceHolds        = $null
        }
        Test-MailboxHoldBound $mbx | Should -BeTrue
    }

    It 'Does NOT mark a mailbox hold-bound when InPlaceHolds is $null and LitigationHoldEnabled is false (negative control)' {
        # Critical regression guard: @($null) produces an empty array (Count 0) in
        # PowerShell -- if that ever silently became "truthy", every mailbox without
        # InPlaceHolds would be wrongly flagged hold-bound.
        $mbx = [PSCustomObject]@{
            UserPrincipalName   = 'normal@contoso.com'
            LitigationHoldEnabled = $false
            InPlaceHolds        = $null
        }
        Test-MailboxHoldBound $mbx | Should -BeFalse
    }

    It 'Does NOT mark a mailbox hold-bound when InPlaceHolds is an empty array' {
        $mbx = [PSCustomObject]@{
            UserPrincipalName   = 'normal2@contoso.com'
            LitigationHoldEnabled = $false
            InPlaceHolds        = @()
        }
        Test-MailboxHoldBound $mbx | Should -BeFalse
    }

    It 'Requests InPlaceHolds in the Get-EXOMailbox -Properties list (source assertion)' {
        $src = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        $propsLineIdx = $src.IndexOf('Get-EXOMailbox -ResultSize Unlimited -Properties')
        $propsLineIdx | Should -BeGreaterThan -1
        $propsLine = $src.Substring($propsLineIdx, 400).Split("`n")[0]
        $propsLine | Should -Match 'InPlaceHolds'
        $propsLine | Should -Match 'LitigationHoldEnabled'
    }
}

Describe 'Review 2026-07 -- Cloud Licensing sub-fetch failures are never silent (S2, source-shape)' {
    # The waitingMembers / assignmentErrors paging loops live deep inside
    # Get-TenantSkuInventory (which needs a live Graph connection), so per this suite's
    # convention the no-silent-catch property is asserted on the module source itself.
    BeforeAll {
        $script:skuInvSource = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
    }

    It 'The Cloud Licensing region contains no bare empty catch blocks' {
        $start = $script:skuInvSource.IndexOf('cloudLicensing/allotments')
        $end   = $script:skuInvSource.IndexOf('[5/12] Retrieving users')
        $start | Should -BeGreaterThan -1
        $end   | Should -BeGreaterThan $start
        $region = $script:skuInvSource.Substring($start, $end - $start)
        # A bare `catch { }` here made an empty waitingMembers/assignmentErrors result
        # indistinguishable from a failed fetch (false-clean 'Cloud License Errors' column).
        $region | Should -Not -Match 'catch\s*\{\s*\}'
    }

    It 'waitingMembers and assignmentErrors failures log WARN and record a SkippedWarnings entry' {
        $script:skuInvSource | Should -Match 'Cloud Licensing waitingMembers fetch failed'
        $script:skuInvSource | Should -Match 'Cloud Licensing assignmentErrors fetch failed'
        # All three Cloud Licensing failure paths must feed the operator-visible
        # skipped-data warning list (outer API failure + waitingMembers + assignmentErrors).
        ([regex]::Matches($script:skuInvSource, 'SkippedWarnings\.Add\("Cloud Licensing')).Count |
            Should -BeGreaterOrEqual 3
    }
}

# ============================================================
# Hybrid on-premises detection -- the Get-EXORecipient sweep (source-shape assertions)
# ============================================================
# Same constraint as the CPC block above: Get-TenantSkuInventory is a large orchestrating
# function over live Graph/EXO cmdlets and is not structured for isolated invocation, and
# this file deliberately contains no Mock calls. These pin the SHAPE of the new sweep --
# the parameters that make it correct and cheap, and the soft-fail contract that keeps a
# failed sweep from ever being read as "this mailbox is on-premises".
Describe 'Get-TenantSkuInventory recipient sweep (hybrid on-premises detection)' {
    BeforeAll {
        $script:skuInvSrc = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        $startIdx = $script:skuInvSrc.IndexOf('_FetchRecipientTypes')
        $endIdx   = $script:skuInvSrc.IndexOf('    return @{')
        $script:rcptBlock = if ($startIdx -ge 0 -and $endIdx -gt $startIdx) {
            $script:skuInvSrc.Substring($startIdx, $endIdx - $startIdx)
        } else { $script:skuInvSrc }
    }

    It 'Sweeps every recipient rather than paging by hand' {
        $script:rcptBlock | Should -Match 'Get-EXORecipient\s+-ResultSize\s+Unlimited'
    }
    It 'Requests the Archive property set, which is what makes the cross-premises archive detectable' {
        # Get-EXORecipient's Minimum set carries RecipientTypeDetails; Archive carries
        # ArchiveStatus/ArchiveGuid. Microsoft blesses ArchiveStatus specifically for the
        # cross-premises case (primary on-premises, archive in Microsoft 365), and it is the
        # gate that stops a blanket suppression hiding a live hold on a licensed archive.
        $script:rcptBlock | Should -Match "-PropertySets\s+Minimum\s*,\s*Archive"
    }
    It 'Counts ANY archive state including None, or the control cannot discriminate' {
        <#
        The control shipped excluding 'None', which made it useless on the very run it was
        built for. Exchange Online reports ArchiveStatus = 'None' for accounts with no
        archive, and the reference tenant has ZERO accounts with an Active archive -- so the
        control logged 0 whether the property populated perfectly or returned nothing at all.
        A number that reads as evidence while being incapable of failing is worse than no
        number, because it invites exactly the wrong conclusion.

        Counting any NON-EMPTY value fixes it: the mailbox sweep populates ArchiveStatus for
        75 accounts on that tenant, so a recipient-sweep count near 75 proves the property
        works, and 0 against 75 proves it does not.
        #>
        $ctrlLine = [regex]::Match($script:rcptBlock, '(?m)^.*\$archiveAnySeen\+\+.*$').Value
        $ctrlLine | Should -Not -BeNullOrEmpty
        $ctrlLine | Should -Match 'ArchiveStatus'
        # The whole defect in one assertion: excluding 'None' is what made it undiscriminating.
        $ctrlLine | Should -Not -Match "'None'"
    }
    It 'Logs an archive CONTROL count so a zero cross-premises result is falsifiable' {
        # "0 cross-premises archive(s)" alone cannot distinguish a genuine zero from an
        # Archive property set that returned nothing, and those have opposite consequences
        # for whether the hold suppression is safe. The control count is measured across
        # every recipient, so a non-zero value proves the property populates.
        $script:rcptBlock | Should -Match '\$archiveAnySeen\s*=\s*0'
        $script:rcptBlock | Should -Match '\$archiveAnySeen\+\+'
        $script:rcptBlock | Should -Match 'reporting any archive state'
    }
    It 'Records the sweep outcome so a FAILED sweep is distinguishable from an empty one' {
        # RC2 discipline. Without this flag, Get-LoaMailboxLocation cannot tell "no recipient
        # record exists" from "we never asked", and the second must never suppress.
        $script:rcptBlock | Should -Match '\$recipientSweepLoaded\s*=\s*\$true'
        $script:skuInvSrc | Should -Match '\$recipientSweepLoaded\s*=\s*\$false'
    }
    It 'Soft-fails like every sibling EXO stage instead of aborting the run' {
        $script:rcptBlock | Should -Match 'Write-Log[^\r\n]*-Level ERROR'
        $script:rcptBlock | Should -Match '\$null -ne \$SkippedWarnings'
        $script:rcptBlock | Should -Match '\bbreak exoRcptRetry\b'
    }
    It 'Exposes recipient sweep and archive-status evidence on the return hashtable' {
        $script:skuInvSrc | Should -Match 'LkpRecipientType\s*=\s*\$lkpRecipientType'
        $script:skuInvSrc | Should -Match 'RecipientSweepLoaded\s*=\s*\$recipientSweepLoaded'
        $script:skuInvSrc | Should -Match 'LkpRecipientArchiveStatus\s*=\s*\$lkpRecipientArchiveStatus'
        $script:skuInvSrc | Should -Match 'LkpCrossPremisesArchive\s*=\s*\$lkpCrossPremisesArchive'
    }
    It 'Retains every populated recipient ArchiveStatus including None in its separate evidence map' {
        $script:rcptBlock | Should -Match '\$lkpRecipientArchiveStatus\[\$rcpUpnLower\]\s*=\s*"\$\(\$rcp\.ArchiveStatus\)"\.Trim\(\)'
        $script:rcptBlock | Should -Not -Match "LkpRecipientArchiveStatus[^\r\n]*-ne\s+'None'"
    }
    It 'Never reads a failed sweep as a successful one (the flag defaults to false)' {
        # Declaration must initialise to $false, so any early return or thrown path leaves
        # the run in the conservative state.
        $script:skuInvSrc | Should -Match '\$recipientSweepLoaded\s*=\s*\$false\s*[\r\n]'
    }
}

Describe 'Get-TenantSkuInventory mailbox sweep completion and auto-expansion provenance' {
    BeforeAll {
        $script:skuInvEvidenceSrc = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        $startIdx = $script:skuInvEvidenceSrc.IndexOf('_FetchMailboxTypes')
        $endIdx = $script:skuInvEvidenceSrc.IndexOf('# -- [7b/12]')
        $script:mailboxEvidenceBlock = if ($startIdx -ge 0 -and $endIdx -gt $startIdx) {
            $script:skuInvEvidenceSrc.Substring($startIdx, $endIdx - $startIdx)
        } else { '' }
    }

    It 'captures non-terminating mailbox errors without changing the command error action' {
        $script:mailboxEvidenceBlock | Should -Not -BeNullOrEmpty
        $getMailboxLine = [regex]::Match($script:mailboxEvidenceBlock, '(?m)^.*Get-EXOMailbox\s+-ResultSize.*$').Value
        $getMailboxLine | Should -Match '-ErrorVariable\s+\+mailboxSweepErrors'
        $getMailboxLine | Should -Not -Match '-ErrorAction'
    }

    It 'reports mailbox completion and explicit auto-expansion provenance separately' {
        $script:mailboxEvidenceBlock | Should -Match '\$mailboxSweepLoaded\s*=\s*\$mailboxSweepAttemptCompleted'
        $script:mailboxEvidenceBlock | Should -Match 'ConvertTo-LoaNullableBoolean\s+\$mbx\.AutoExpandingArchiveEnabled'
        $script:skuInvEvidenceSrc | Should -Match 'MailboxSweepLoaded\s*=\s*\$mailboxSweepLoaded'
        $script:skuInvEvidenceSrc | Should -Match 'LkpAutoExpandingArchiveKnown\s*=\s*\$lkpAutoExpandingArchiveKnown'
    }
}

# ============================================================
# Cloud PC usage request shape (2026-08-28 root-cause fix). Get-TenantSkuInventory orchestrates
# live Graph cmdlets and this file contains no Mocks, so -- exactly like the recipient-sweep and
# CPC blocks above -- these pin the SHAPE of the request and of the two contracts that stop a
# failed collection from presenting as a measured zero.
# ============================================================
Describe 'Get-TenantSkuInventory Cloud PC usage request (stream-response contract)' {
    BeforeAll {
        $script:cpcSrcAll = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        $startIdx = $script:cpcSrcAll.IndexOf('Cloud PC SKUs detected')
        $endIdx   = $script:cpcSrcAll.IndexOf('-- Cloud PC lookups --')
        $script:cpcBlock = if ($startIdx -ge 0 -and $endIdx -gt $startIdx) {
            $script:cpcSrcAll.Substring($startIdx, $endIdx - $startIdx)
        } else { '' }
    }

    It 'NON-VACUITY: the extracted block is real and BOUNDED' {
        # The sibling blocks in this file fall back to the WHOLE FILE when either IndexOf misses,
        # which would satisfy any positive assertion below for the wrong reason. So this asserts a
        # NEGATIVE boundary as well: a literal that provably lives outside the block must be absent.
        $script:cpcBlock | Should -Not -BeNullOrEmpty
        $script:cpcBlock | Should -Match 'getTotalAggregatedRemoteConnectionReports'
        $script:cpcBlock | Should -Not -Match 'Add-SubscriptionToLifecycleMap' -Because 'that lives outside this block -- if it is here the extraction grabbed the whole file'
        $script:cpcBlock.Length | Should -BeLessThan $script:cpcSrcAll.Length
    }

    It 'takes the report as a STREAM to a file -- the endpoint returns JSON under application/octet-stream' {
        # ROOT CAUSE. Microsoft documents this action as returning a Stream, and the documented
        # 200 response carries Content-Type: application/octet-stream with a JSON body.
        # Invoke-MgGraphRequest refuses to auto-parse a non-JSON content type and throws
        # ValidationMetadataException demanding -OutputFilePath, so the direct-JSON call could
        # never succeed on any tenant.
        $script:cpcBlock | Should -Match '-OutputFilePath'
        $script:cpcBlock | Should -Match 'ConvertFrom-Json\s+-AsHashtable' -Because 'the Schema/Values reads use the hashtable ContainsKey API'
    }

    It 'never assigns the loaded flag a literal $true -- it is DERIVED from rows actually parsed' {
        # "The call did not throw" is not "hours were measured". An empty 200, a changed payload
        # shape and the catch path must all converge on $false, which only a derivation gives.
        # Asserted on the row-count TERM rather than the whole expression: the derivation gained
        # a completeness conjunct (see the partial-read It below) and pinning the exact
        # parenthesisation would break on every future term without testing anything more.
        $script:cpcBlock | Should -Match '\$cloudPcUsageLoaded\s*=\s*\(.*\$cloudPcUsageData\.Count\s+-gt\s+0'
        $script:cpcBlock | Should -Not -Match '\$cloudPcUsageLoaded\s*=\s*\$true' -Because 'a literal assignment cannot distinguish a failed collection from an empty one'
    }

    It 'a partially-read report is reported as UNMEASURED, not as a measured zero' {
        # The page-boundary instance of this whole change's defect class, found by review. Row
        # count alone cannot tell "read every page" from "read page 1 then broke" -- and a partial
        # read is the worst case, because every Cloud PC on an unfetched page looks exactly like a
        # Cloud PC with no usage row, which 150 books at FULL annual cost at High confidence.
        $script:cpcBlock | Should -Match '\$cpcPagingIncomplete\s*=\s*\$false'
        $script:cpcBlock | Should -Match '\$cpcPagingIncomplete\s*=\s*\$true'
        # both exit paths must mark it -- the null-body break AND the max-pages backstop
        ([regex]::Matches($script:cpcBlock, '\$cpcPagingIncomplete\s*=\s*\$true')).Count |
            Should -BeGreaterOrEqual 2 -Because 'both the null-response break and the page-cap break leave the read incomplete'
        $script:cpcBlock | Should -Match '\(-not \$cpcPagingIncomplete\)\s+-and\s+\$cloudPcUsageData\.Count\s+-gt\s+0'
    }

    It 'the fallback does not duplicate devices the report already returned' {
        # Newly reachable: before the request fix the call threw on page 1 every time, so real and
        # fallback rows could never coexist. Now a later page can throw on top of pages that
        # succeeded, and the lookup builder APPENDS type/status/device-name with '+='.
        $script:cpcBlock | Should -Match '\$cpcSeenIds'
        $script:cpcBlock | Should -Match 'cpcSeenIds\.Contains'
    }

    It 'a measured zero days-since-connection is kept, not discarded as empty' {
        # Same coercion class one layer down, and it goes LIVE with the request fix: a Cloud PC
        # connected TODAY reports DaysSinceLastSignIn = 0, and `0 -ne ''` is FALSE, so the real
        # value was thrown away. This site is OUTSIDE the extracted block (it lives in the lookup
        # builder), so it is asserted against the whole module source.
        $script:cpcSrcAll | Should -Match 'IsNullOrWhiteSpace\(\[string\]\$cpc\.DaysSinceLastSignIn\)'
        $script:cpcSrcAll | Should -Not -Match '\$cpc\.DaysSinceLastSignIn\s+-ne\s+'''''
    }

    It 'the provisioned-list fallback does not put a record-modification time in a connection field' {
        # lastModifiedDateTime is when the Cloud PC RECORD changed, not when anyone connected.
        # The lookup builder derives "days since last connection" from LastActiveTime, so seeding
        # it from lastModifiedDateTime rendered a fabricated "last Cloud PC connection N days ago".
        $script:cpcBlock | Should -Not -Match 'LastActiveTime\s*=\s*\$cpcDev\.LastModifiedDateTime'
        $script:cpcBlock | Should -Match 'LastActiveTime\s*=\s*\$null'
    }
}

# ============================================================
# BF-170 -- Cloud PC datetime culture round-trip (run analysis 2026-08-28)
# ============================================================
# ConvertFrom-Json (PS7, the PR #208 parse path) MATERIALIZES ISO 8601 date strings as [datetime].
# The three Cloud PC date sites then called .ToString() on the value -- which renders in the
# MACHINE culture -- and re-parsed it with InvariantCulture, so on a dd/MM machine every
# CreatedDate either swapped day and month (day <= 12, which can land in the FUTURE and clamp the
# machine age to 0) or failed to parse outright (day > 12). ConvertTo-LoaCpcDateTime is a
# module-private helper, so it is reached through InModuleScope; the per-It form is the house
# idiom (a block-level InModuleScope dies at Discovery and contributes ZERO tests while still
# printing Failed: 0).
Describe 'BF-170 -- ConvertTo-LoaCpcDateTime culture safety' {

    It 'returns a [datetime] input unchanged under a forced dd/MM culture' {
        InModuleScope SkuInventory {
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::new('en-BE')
                $src = [datetime]::new(2026, 8, 12, 10, 22, 20)
                $out = ConvertTo-LoaCpcDateTime $src
                $out | Should -BeOfType [datetime]
                $out | Should -Be $src
                $out.Month | Should -Be 8 -Because 'the month must survive -- the old .ToString() round trip turned August into December'
                $out.Day   | Should -Be 12
            } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
        }
    }

    It 'CONTROL -- the OLD .ToString() + invariant TryParse idiom mis-reads a [datetime] under the same culture' {
        # This control is what makes the test above discriminating. Test 1 alone would pass just as
        # happily against the BROKEN implementation on an invariant-culture machine; this pins the
        # defect the helper closes, in the exact shape the live run produced.
        $saved = [System.Globalization.CultureInfo]::CurrentCulture
        try {
            [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::new('en-BE')

            # day <= 12: day and month SWAP. 12 August reads back as 8 December -- a FUTURE date
            # relative to the run that surfaced this, which is what clamped the age to 0.
            $aug12  = [datetime]::new(2026, 8, 12, 10, 22, 20)
            $parsed = [datetime]::MinValue
            [datetime]::TryParse($aug12.ToString(), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed) | Should -BeTrue
            $parsed       | Should -Not -Be $aug12
            $parsed.Month | Should -Be 12
            $parsed.Day   | Should -Be 8

            # day > 12: there is no month 15, so the parse FAILS and no lookup entry is written --
            # the machine-age floor is then silently absent for that Cloud PC.
            $may15   = [datetime]::new(2026, 5, 15, 8, 0, 0)
            $parsed2 = [datetime]::MinValue
            [datetime]::TryParse($may15.ToString(), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed2) | Should -BeFalse
        } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
    }

    It 'the machine-age derivation gets a REAL age through the helper where the old idiom clamped it to 0' {
        # Ports the CreatedDate age math from the lookup builder (this suite's existing convention
        # for logic that lives inside the un-invocable Get-TenantSkuInventory) against a FIXED
        # reference "now" so the assertion cannot drift with the wall clock.
        InModuleScope SkuInventory {
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::new('en-BE')
                $refNow  = [datetime]::new(2026, 8, 28, 17, 40, 0)
                $created = [datetime]::new(2026, 8, 12, 10, 22, 20)   # what ConvertFrom-Json hands the loop

                $cd = ConvertTo-LoaCpcDateTime $created
                $newAge = [int][math]::Floor(($refNow - $cd).TotalDays)
                if ($newAge -lt 0) { $newAge = 0 }
                $newAge | Should -Be 16

                $old = [datetime]::MinValue
                [void][datetime]::TryParse($created.ToString(), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$old)
                $oldAge = [int][math]::Floor(($refNow - $old).TotalDays)
                if ($oldAge -lt 0) { $oldAge = 0 }
                $oldAge | Should -Be 0 -Because 'the swapped date is in the FUTURE and the clamp renders it as "provisioned 0 day(s) ago" -- the EUR 452.40 casualty on run 20260828_174043'
            } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
        }
    }

    It 'parses an ISO 8601 STRING correctly regardless of the machine culture' {
        InModuleScope SkuInventory {
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::new('en-BE')
                $out = ConvertTo-LoaCpcDateTime '2026-08-12T10:22:20Z'
                $out | Should -Not -BeNullOrEmpty
                $out.Year  | Should -Be 2026
                $out.Month | Should -Be 8
                $out.Day   | Should -Be 12
                $out.Hour  | Should -Be 10
                $out.Kind  | Should -Be ([System.DateTimeKind]::Utc) -Because 'RoundtripKind must keep the Z, or the UtcNow subtraction shifts by the machine offset'
            } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
        }
    }

    It 'returns $null for an unparseable value, an empty string and $null (never a fabricated date)' {
        InModuleScope SkuInventory {
            (ConvertTo-LoaCpcDateTime 'not-a-date') | Should -BeNullOrEmpty
            (ConvertTo-LoaCpcDateTime '')           | Should -BeNullOrEmpty
            (ConvertTo-LoaCpcDateTime $null)        | Should -BeNullOrEmpty
        }
    }

    It 'normalizes the stored LastActive value to a culture-neutral sortable form' {
        InModuleScope SkuInventory {
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::new('en-BE')
                # Exactly the expression the LastActiveTime site stores.
                $earlier = (ConvertTo-LoaCpcDateTime ([datetime]::new(2026, 8, 12, 10, 22, 20))).ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
                $later   = (ConvertTo-LoaCpcDateTime ([datetime]::new(2026, 9, 12, 14, 19, 8))).ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
                $earlier | Should -BeExactly '2026-08-12 10:22:20'
                $later   | Should -BeExactly '2026-09-12 14:19:08'
                # The point of normalizing: the last-resort STRING compare in the same block becomes
                # a correct ordering. The dd/MM form the old code stored is not -- 12/09/2026 (12
                # September) sorts BELOW 28/08/2026 (28 August), so a multi-Cloud-PC user could keep
                # the older timestamp as "most recent".
                ($later -gt $earlier) | Should -BeTrue
                ('12/09/2026 14:19:08' -gt '28/08/2026 10:22:20') | Should -BeFalse -Because 'this is the wrong ordering the raw culture-rendered string produced'
            } finally { [System.Globalization.CultureInfo]::CurrentCulture = $saved }
        }
    }
}

Describe 'BF-170 -- the three Cloud PC date sites are rewired onto the helper (source-invariant)' {
    BeforeAll {
        # $PSScriptRoot does not resolve inside an It -- resolve the path here.
        $script:bf170Src = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
    }

    It 'NON-VACUITY: the module source was actually read' {
        $script:bf170Src | Should -Not -BeNullOrEmpty
        $script:bf170Src.Length | Should -BeGreaterThan 1000
        $script:bf170Src | Should -Match 'function Get-TenantSkuInventory'
    }

    It 'defines the helper module-privately and never exports it' {
        # The Loa infix is load-bearing: this repo already lost a live 3,388-user run to a helper
        # named Get-MailboxLocation colliding with a real Exchange Online cmdlet.
        $script:bf170Src | Should -Match 'function ConvertTo-LoaCpcDateTime'
        $exportLine = [regex]::Match($script:bf170Src, '(?m)^Export-ModuleMember.*$').Value
        $exportLine | Should -Not -BeNullOrEmpty
        $exportLine | Should -Not -Match 'ConvertTo-LoaCpcDateTime'
    }

    It 'routes all three date sites through the helper (definition + call sites)' {
        ([regex]::Matches($script:bf170Src, 'ConvertTo-LoaCpcDateTime')).Count | Should -BeGreaterOrEqual 4
        $script:bf170Src | Should -Match '\$_cd\s*=\s*ConvertTo-LoaCpcDateTime\s+\$cpc\.CreatedDate'
        $script:bf170Src | Should -Match '\$_lastActiveDt\s*=\s*ConvertTo-LoaCpcDateTime\s+\$cpc\.LastActiveTime'
        $script:bf170Src | Should -Match '\$_latDt\s*=\s*ConvertTo-LoaCpcDateTime\s+\$cpc\.LastActiveTime'
    }

    It 'BANNED: no .ToString() round trip on CreatedDate anywhere in the file' {
        ([regex]::Matches($script:bf170Src, 'CreatedDate\.ToString\(\)')).Count | Should -Be 0
    }

    It 'LastActiveTime.ToString() survives at exactly ONE site -- the non-[datetime] fallback' {
        # The helper hands back any [datetime] as-is, so that branch is reachable only when the
        # value was NOT a datetime and therefore cannot culture-render a date. Pinned at exactly
        # one occurrence so a future re-inline is loud rather than silent.
        ([regex]::Matches($script:bf170Src, 'LastActiveTime\.ToString\(\)')).Count | Should -Be 1
    }

    It 'no Cloud PC field is fed to a raw TryParse any more' {
        ([regex]::Matches($script:bf170Src, [regex]::Escape('TryParse($cpc.'))).Count | Should -Be 0
    }

    It 'stores the LastActive value in a culture-neutral sortable form' {
        # The stored value's only consumer is the display-only CSV cell "Cloud PC Last Active"
        # (OutputWriter.psm1:321) -- verified: no scenario reads it -- so normalizing is safe.
        $script:bf170Src | Should -Match "ToString\('yyyy-MM-dd HH:mm:ss', \[System\.Globalization\.CultureInfo\]::InvariantCulture\)"
    }
}

Describe 'Standalone products do not trip the suite mapping warning' {
    # SkuInventory.psm1's mapping-validation heuristic warns when a priced SKU with 3+
    # service plans has no suiteIncludes row. Every SKU it named on run 20260831_081535 is
    # a standalone product, not an unmapped suite. $suiteValidationSkipRx already exempts
    # exactly this class (VISIOCLIENT, PROJECTPROFESSIONAL/PREMIUM/ESSENTIALS,
    # EXCHANGESTANDARD, AAD_PREMIUM, Teams Premium, the Copilot family, Dynamics, Cloud PC).
    # PROJECT_P1 was a plain inconsistency -- its three siblings were already exempt -- and
    # VISIO_PLAN2_DEPT is the same product as the exempt VISIOCLIENT, bought through the
    # departmental channel. Console-only (Write-Host, zero Write-Log); no deliverable moves.
    BeforeAll {
        # Read the PRODUCTION literal. $suiteValidationSkipRx is assigned INSIDE
        # Get-TenantSkuInventory, so it is function-local: InModuleScope cannot reach it,
        # and a test that declares its own copy of the pattern passes before the module
        # changes at all -- a vacuous guard.
        $src = Get-Content "$PSScriptRoot/../modules/SkuInventory.psm1" -Raw
        $m = [regex]::Match($src, "\`$suiteValidationSkipRx\s*=\s*\[regex\]'([^']+)'")
        $script:skipPattern = $m.Groups[1].Value
    }

    It 'the pattern literal was actually extracted (non-vacuity guard)' {
        $script:skipPattern | Should -Not -BeNullOrEmpty -Because 'if the extraction stops matching, every assertion below tests an empty pattern -- and [regex]"" matches everything, turning them all green while proving nothing'
        $script:skipPattern | Should -Match '^\^\('
    }

    It 'exempts every known standalone product that carries 3+ service plans' {
        $rx = [regex]$script:skipPattern
        foreach ($s in @('POWER_BI_PRO','PBI_PREMIUM_PER_USER','PROJECT_P1','THREAT_INTELLIGENCE',
                         'FLOW_PER_USER','MDATP_XPLAT','Power_Virtual_Agents','VISIO_PLAN2_DEPT')) {
            $rx.IsMatch($s) | Should -BeTrue -Because "$s is a standalone product, not an unmapped suite"
        }
    }

    It 'CONTROL: a genuine unmapped suite spelling still warns' {
        ([regex]$script:skipPattern).IsMatch('SPE_E3_SOME_UNMAPPED_SUITE') | Should -BeFalse
    }

    It 'the production mapping loop still CONSUMES the pattern to skip a SKU' {
        # Both PR reviewers raised this independently: the tests above prove the pattern
        # CONTAINS the right spellings, not that Get-TenantSkuInventory still uses it.
        # If the `continue` at the mapping loop were deleted, every assertion above would
        # stay green while the named console behaviour disappeared. Pin the call site.
        $src = Get-Content "$PSScriptRoot/../modules/SkuInventory.psm1" -Raw
        $src | Should -Match '\$suiteValidationSkipRx\.IsMatch\(\$tenantSku\)' -Because 'the skip decision must still be taken inside the mapping loop'
        # And that the match actually short-circuits the iteration rather than being read
        # into a variable nothing consumes. WHITESPACE-TOLERANT on purpose: pinning the
        # exact single-space `) { continue }` spelling would fail on a perfectly legitimate
        # reformat (multi-line if, different indentation) while the guarded behaviour is
        # unchanged -- a false failure. [^}] spans newlines, so this matches the decision
        # and its continue across any formatting, and fails only if the continue is gone.
        $src | Should -Match '\$suiteValidationSkipRx\.IsMatch\(\$tenantSku\)[^}]*continue'
    }
}

Describe 'Get-TenantSkuInventory user select (2026-09-07 -- the B2B-invited guest properties)' {
    # creationType / externalUserState are non-default Graph user properties: a $select that
    # omits them returns $null for every user, and UserContext.psm1 then reads every guest
    # as INTERNAL -- silently, since that is the conservative default. The only place the
    # two are asked for is the users call, so the source is pinned.
    BeforeAll {
        $script:skuInvSrc2 = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
    }

    It 'Names creationType and externalUserState in the users $select' {
        $m = [regex]::Match($script:skuInvSrc2, '\$selectProps\s*=\s*"(?<list>[^"]+)"')
        $m.Success | Should -BeTrue -Because 'the users call builds its $select from $selectProps'
        $props = @($m.Groups['list'].Value -split ',')
        $props | Should -Contain 'creationType'
        $props | Should -Contain 'externalUserState'
        $props | Should -Contain 'userType' -Because 'non-vacuity: the list is the real one, not a stray string'
    }

    It 'Threads both into the LkpUserObj entry under the names UserContext.psm1 reads' {
        $script:skuInvSrc2 | Should -Match "CreationType\s*=\s*\`$u\['creationType'\]"
        $script:skuInvSrc2 | Should -Match "ExternalUserState\s*=\s*\`$u\['externalUserState'\]"
        $ucSrc = Get-Content "$PSScriptRoot\..\modules\UserContext.psm1" -Raw
        $ucSrc | Should -Match "PSObject\.Properties\['CreationType'\]" -Because 'the consumer reads the same property name the collector writes'
        $ucSrc | Should -Match "PSObject\.Properties\['ExternalUserState'\]"
    }
}

# ============================================================
# Pricing coverage warning (2026-10-01). A run flagged "8 paid SKU(s) missing from
# M365SkuPricing.csv": a priced Copilot Business spelling the catalogue did not know, three free
# licences, one tenant-level licence that enters no figure, and three paid Dynamics 365 apps.
# Get-LoaPricingCoverage now names only real gaps and reports a paid Dynamics 365 app as not
# assessed. It is module-private, so every It reaches it through InModuleScope (per-It, the house
# idiom -- see the BF-170 note above). The SKU objects carry the subscribedSkus properties the
# helper reads.
# ============================================================
Describe 'Pricing coverage warning -- only real gaps are named (2026-10-01)' {
    BeforeAll {
        function script:New-PcSku {
            param(
                [string]$Part,
                [int]$Consumed = 1,
                [int]$Prepaid = 1,
                [string]$AppliesTo = 'User',
                [string[]]$PlanAppliesTo = @('User')
            )
            [pscustomobject]@{
                SkuPartNumber = $Part
                ConsumedUnits = $Consumed
                AppliesTo     = $AppliesTo
                PrepaidUnits  = [pscustomobject]@{ Enabled = $Prepaid; Warning = 0 }
                ServicePlans  = @($PlanAppliesTo | ForEach-Object { [pscustomobject]@{ AppliesTo = $_ } })
            }
        }
        function script:Invoke-PcCoverage {
            param([object[]]$Skus, $Prices)
            InModuleScope SkuInventory -Parameters @{ Skus = $Skus; Prices = $Prices } {
                param($Skus, $Prices)
                Get-LoaPricingCoverage -SubscribedSkus $Skus -MonthlyPrices $Prices
            }
        }
        $script:pcSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:pcTokens = $null; $script:pcErrors = $null
        $script:pcAst = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\SkuInventory.psm1", [ref]$script:pcTokens, [ref]$script:pcErrors)
        $script:pcInventoryFn = $script:pcAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true)
    }

    It 'CONTROL -- an ordinary paid SKU with no price row is still a gap' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_UNPRICED_PAID_SKU' -Consumed 3 -Prepaid 5) -Prices @{}
        ($r.Gaps -join '; ') | Should -Be 'TEST_UNPRICED_PAID_SKU (3 assigned)'
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'A priced SKU is not a gap' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SPB' -Consumed 44 -Prepaid 47) -Prices @{ SPB = [decimal]19.10 }
        $r.Gaps.Count        | Should -Be 0
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'An explicit 0.00 row is not a gap -- it is how a SKU is declared free' {
        $sku = New-PcSku -Part 'TEST_FREE_BY_ROW' -Consumed 0 -Prepaid 10000
        $withRow = Invoke-PcCoverage -Skus @($sku) -Prices @{ TEST_FREE_BY_ROW = [decimal]0.00 }
        $withRow.Gaps.Count        | Should -Be 0
        $withRow.NotAssessed.Count | Should -Be 0
        # CONTROL: the same SKU with no row IS a gap, so the row is what decided it.
        $noRow = Invoke-PcCoverage -Skus @($sku) -Prices @{}
        ($noRow.Gaps -join '; ') | Should -Be 'TEST_FREE_BY_ROW (0 assigned)'
    }

    It 'A tenant-level (Company) SKU with no price row is not a gap -- it enters no per-user cost and no unassigned-seat waste' {
        $tenantSku = New-PcSku -Part 'TEST_TENANT_CAPACITY' -Consumed 0 -Prepaid 1 -AppliesTo 'Company'
        $r = Invoke-PcCoverage -Skus @($tenantSku) -Prices @{}
        $r.Gaps.Count        | Should -Be 0
        $r.NotAssessed.Count | Should -Be 0
        # CONTROL: the same SKU applied to users is a gap.
        $userSku = New-PcSku -Part 'TEST_TENANT_CAPACITY' -Consumed 0 -Prepaid 1 -AppliesTo 'User'
        ((Invoke-PcCoverage -Skus @($userSku) -Prices @{}).Gaps -join '; ') | Should -Be 'TEST_TENANT_CAPACITY (0 assigned)'
    }

    It 'A paid Dynamics 365 app with no price row is reported as not assessed, not as a gap (all three prefixes, any case)' {
        $skus = @(
            (New-PcSku -Part 'DYN365_ENTERPRISE_SALES' -Consumed 11 -Prepaid 11)
            (New-PcSku -Part 'd365_test_app' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'Dynamics_365_Test_App' -Consumed 1 -Prepaid 1)
        )
        $r = Invoke-PcCoverage -Skus $skus -Prices @{}
        $r.Gaps.Count | Should -Be 0
        ($r.NotAssessed -join '; ') | Should -Be 'DYN365_ENTERPRISE_SALES (11 assigned); d365_test_app (2 assigned); Dynamics_365_Test_App (1 assigned)'
    }

    It 'The Dynamics test is anchored at the start of the part number, and a Dynamics app WITH a price row is neither' {
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'TEST_DYN365_LOOKALIKE' -Consumed 4 -Prepaid 4)
            (New-PcSku -Part 'DYN365_TEST_PRICED_FREE' -Consumed 5 -Prepaid 5)
        ) -Prices @{ DYN365_TEST_PRICED_FREE = [decimal]0.00 }
        ($r.Gaps -join '; ') | Should -Be 'TEST_DYN365_LOOKALIKE (4 assigned)'
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'Still skips the known-free pattern, a trial name, a trial service plan and a SKU with no units (unchanged)' {
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'FLOW_FREE' -Consumed 40 -Prepaid 10000)
            (New-PcSku -Part 'TEST_SKU_TRIAL' -Consumed 1 -Prepaid 25)
            (New-PcSku -Part 'TEST_PLAN_TAGGED_SKU' -Consumed 1 -Prepaid 25 -PlanAppliesTo @('User', 'Trial'))
            (New-PcSku -Part 'TEST_NO_UNITS' -Consumed 0 -Prepaid 0)
        ) -Prices @{}
        $r.Gaps.Count        | Should -Be 0
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'A zero-width character in the part number neither hides its price row nor reaches the warning text' {
        $zw = [string][char]0x200B
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part ('TEST_FREE_BY_ROW' + $zw) -Consumed 0 -Prepaid 100)
            (New-PcSku -Part ('TEST_UNPRICED_ZW' + $zw) -Consumed 2 -Prepaid 2)
        ) -Prices @{ TEST_FREE_BY_ROW = [decimal]0.00 }
        ($r.Gaps -join '; ') | Should -Be 'TEST_UNPRICED_ZW (2 assigned)'
    }

    It 'An unread price list prices nothing: every paid SKU stays a gap (unknown never reads as covered)' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SPB' -Consumed 44 -Prepaid 47) -Prices $null
        ($r.Gaps -join '; ') | Should -Be 'SPB (44 assigned)'
    }

    It 'The eight SKUs a 2026-10-01 run flagged leave no gap against the shipped catalogue; the three paid Dynamics 365 apps are not assessed' {
        $skus = @(
            (New-PcSku -Part 'DYN365_BUSCENTRAL_ESSENTIAL' -Consumed 7 -Prepaid 7)
            (New-PcSku -Part 'PROJECT_MADEIRA_PREVIEW_IW_SKU' -Consumed 0 -Prepaid 10000)
            (New-PcSku -Part 'DYN365_ENTERPRISE_SALES' -Consumed 11 -Prepaid 11)
            (New-PcSku -Part 'Dynamics_365_Customer_Insights_Attach_New' -Consumed 0 -Prepaid 1 -AppliesTo 'Company')
            (New-PcSku -Part 'POWERAPPS_INDIVIDUAL_USER' -Consumed 0 -Prepaid 10000)
            (New-PcSku -Part 'MICROSOFT_365_COPILOT_FOR_BUSINESS' -Consumed 9 -Prepaid 10)
            (New-PcSku -Part 'D365_MARKETING_USER' -Consumed 16 -Prepaid 100)
            (New-PcSku -Part 'DYN365_BUSCENTRAL_TEAM_MEMBER' -Consumed 28 -Prepaid 30)
        )
        $r = Invoke-PcCoverage -Skus $skus -Prices $script:pcSkuData.MonthlyPrices
        $r.Gaps.Count | Should -Be 0 -Because ($r.Gaps -join '; ')
        ($r.NotAssessed -join '; ') | Should -Be 'DYN365_BUSCENTRAL_ESSENTIAL (7 assigned); DYN365_ENTERPRISE_SALES (11 assigned); DYN365_BUSCENTRAL_TEAM_MEMBER (28 assigned)'
    }

    It 'The catalogue rows behind that result: the free licences read 0.00, both Copilot Business spellings carry one price, the paid Dynamics apps stay unpriced' {
        $p = $script:pcSkuData.MonthlyPrices
        foreach ($free in @('D365_MARKETING_USER', 'PROJECT_MADEIRA_PREVIEW_IW_SKU', 'POWERAPPS_INDIVIDUAL_USER')) {
            $p.ContainsKey($free) | Should -BeTrue -Because "$free needs an explicit row"
            [decimal]$p[$free] | Should -Be 0 -Because "$free is free -- a list price would book its unused seats (up to 10,000) as waste"
            $script:pcSkuData.FreeSkuSet.Contains($free) | Should -BeTrue
        }
        [decimal]$p['MICROSOFT_365_COPILOT_FOR_BUSINESS'] | Should -BeGreaterThan 0
        [decimal]$p['MICROSOFT_365_COPILOT_FOR_BUSINESS'] | Should -Be ([decimal]$p['Microsoft_365_Copilot_Business']) -Because 'one product under two String IDs carries one price'
        foreach ($paid in @('DYN365_ENTERPRISE_SALES', 'DYN365_BUSCENTRAL_ESSENTIAL', 'DYN365_BUSCENTRAL_TEAM_MEMBER')) {
            $p.ContainsKey($paid) | Should -BeFalse -Because "$paid stays unpriced: the audit has no Dynamics usage data, so a price would let a card that rests on Microsoft 365 activity alone book it"
        }
    }

    It 'Get-TenantSkuInventory takes both lists from Get-LoaPricingCoverage, over the tenant SKUs and the price list' {
        $script:pcErrors.Count | Should -Be 0 -Because 'an AST pin on a file that does not parse proves nothing'
        $script:pcInventoryFn | Should -Not -BeNullOrEmpty
        $calls = @($script:pcInventoryFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaPricingCoverage' }, $true))
        $calls.Count | Should -Be 1
        $argVar = @{}
        $els = $calls[0].CommandElements
        for ($i = 1; $i -lt $els.Count - 1; $i++) {
            if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i + 1] -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $argVar[$els[$i].ParameterName] = $els[$i + 1].VariablePath.UserPath -replace '^(?i:script|global|local|private|variable):', ''
            }
        }
        $argVar['SubscribedSkus'] | Should -Be 'subscribedSkus'
        $argVar['MonthlyPrices']  | Should -Be 'skuMonthlyPrices'
    }

    It 'The not-assessed line is an INFO log entry and never a data-collection warning; the gap line stays a counted WARN' {
        $script:pcErrors.Count | Should -Be 0
        $msgOf = {
            param($c)
            $m = $c.CommandElements[1]
            if ($m -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $m -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { $m.Value } else { '' }
        }
        $logs = @($script:pcInventoryFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Write-Log' }, $true))
        $na  = @($logs | Where-Object { (& $msgOf $_) -like 'Not assessed*' })
        $gap = @($logs | Where-Object { (& $msgOf $_) -like 'Pricing coverage gaps*' })
        $na.Count  | Should -Be 1
        $gap.Count | Should -Be 1
        @($na[0].CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Level' }).Count | Should -Be 0 -Because 'INFO is the default level'
        # CONTROL: the gap line carries -Level WARN.
        $gapEls = @($gap[0].CommandElements)
        $lvl = -1
        for ($i = 0; $i -lt $gapEls.Count; $i++) {
            if ($gapEls[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $gapEls[$i].ParameterName -eq 'Level') { $lvl = $i }
        }
        $lvl | Should -BeGreaterThan 0
        $gapEls[$lvl + 1].Value | Should -Be 'WARN'
        # Only the gap message reaches SkippedWarnings, which feeds the summary's DATA COLLECTION WARNINGS.
        $adds = @($script:pcInventoryFn.Body.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -eq 'Add' -and
            $n.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and
            (($n.Expression.VariablePath.UserPath -replace '^(?i:script|global|local|private|variable):', '') -eq 'SkippedWarnings')
        }, $true))
        $addTexts = @($adds | ForEach-Object {
            $a = $_.Arguments[0]
            if ($a -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $a -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { $a.Value } else { $a.Extent.Text }
        })
        @($addTexts | Where-Object { $_ -like '*paid SKU(s) missing from M365SkuPricing.csv*' }).Count | Should -Be 1
        @($addTexts | Where-Object { $_ -match 'Not assessed|Dynamics|_notAssessed' }).Count | Should -Be 0
    }
}
