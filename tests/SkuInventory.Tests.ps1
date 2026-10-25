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
        # 2026-10-01: both Copilot Business spellings -- the pattern is case-sensitive, so the
        # tenant's upper-case String ID needs its own alternative.
        foreach ($s in @('POWER_BI_PRO','PBI_PREMIUM_PER_USER','PROJECT_P1','THREAT_INTELLIGENCE',
                         'FLOW_PER_USER','POWERAPPS_PER_USER','MDATP_XPLAT','Power_Virtual_Agents','VISIO_PLAN2_DEPT',
                         'Microsoft_365_Copilot_Business','MICROSOFT_365_COPILOT_FOR_BUSINESS')) {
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
# assessed; Write-LoaPricingCoverageReport prints and logs the two lists. Both are
# module-private, so every It reaches them through InModuleScope (per-It, the house idiom --
# see the BF-170 note above). The SKU objects carry the subscribedSkus properties the helper
# reads. Every seat count below is invented.
# ============================================================
Describe 'Pricing coverage warning -- only real gaps are named (2026-10-01)' {
    BeforeAll {
        function script:New-PcSku {
            param(
                [string]$Part,
                [int]$Consumed = 1,
                [int]$Prepaid = 1,
                [int]$Warning = 0,
                $AppliesTo = 'User',
                [string[]]$PlanAppliesTo = @('User'),
                [string]$Status = 'Enabled'
            )
            [pscustomobject]@{
                SkuPartNumber = $Part
                ConsumedUnits = $Consumed
                CapabilityStatus = $Status
                AppliesTo     = $AppliesTo
                PrepaidUnits  = [pscustomobject]@{ Enabled = $Prepaid; Warning = $Warning }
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
        # A READ price list: one unrelated row, so the list is not empty -- a null or empty list
        # is the unread case, tested on its own. Each It adds the rows it needs.
        function script:New-PcPrices {
            param([hashtable]$Rows = @{})
            $p = @{ SPB = [decimal]19.10 }
            foreach ($k in $Rows.Keys) { $p[$k] = $Rows[$k] }
            $p
        }
        # The text of the [regex]'...' literal a variable is assigned in a module, read off disk through the parser (never a grep of the file:
        # a part number named in a comment is not in the pattern, and a pattern spelled in another order is still the pattern).
        function script:Get-PcRegexLiteral {
            param([string]$Path, [string]$Variable)
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
            if ($errors.Count -gt 0) { throw "$Path does not parse" }
            $assigns = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $Variable }, $true))
            if ($assigns.Count -ne 1) { throw "expected one assignment to $Variable in $Path, found $($assigns.Count)" }
            $literals = @($assigns[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
            if ($literals.Count -ne 1) { throw "expected one string literal in the assignment to $Variable, found $($literals.Count)" }
            return [string]$literals[0].Value
        }
        # Every string in the tree that is a REGEX ALTERNATION (it carries a '|') naming a Dynamics 365 part-number prefix. A plain part number
        # such as 'D365_MARKETING_USER' (the verified-free list) has no alternation and is not a copy of the pattern.
        function script:Find-PcDynamicsAlternation {
            param($Ast)
            return $Ast.FindAll({
                param($n)
                ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) -and
                ([string]$n.Value) -match '\|' -and ([string]$n.Value) -match '(?i)(DYN365_|D365_|Dynamics_365_)'
            }, $true)
        }
        $script:pcSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:pcTokens = $null; $script:pcErrors = $null
        $script:pcAst = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\SkuInventory.psm1", [ref]$script:pcTokens, [ref]$script:pcErrors)
        $script:pcInventoryFn = $script:pcAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true)
        $script:pcCoverageFn = $script:pcAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaPricingCoverage' }, $true)
    }

    It 'CONTROL -- an ordinary paid SKU with no price row is a gap' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_UNPRICED_PAID_SKU' -Consumed 3 -Prepaid 5) -Prices (New-PcPrices)
        ($r.Gaps -join '; ') | Should -Be 'TEST_UNPRICED_PAID_SKU (3 assigned)'
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'A SKU priced above zero is not a gap' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SPB' -Consumed 12 -Prepaid 15) -Prices (New-PcPrices)
        $r.Gaps.Count        | Should -Be 0
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'A 0.00 row alone is no price: outside the verified-free list the SKU stays a gap, because some rows are placeholders' {
        $sku = New-PcSku -Part 'TEST_PLACEHOLDER_ROW' -Consumed 5 -Prepaid 5
        $zeroRow = Invoke-PcCoverage -Skus @($sku) -Prices (New-PcPrices @{ TEST_PLACEHOLDER_ROW = [decimal]0.00 })
        ($zeroRow.Gaps -join '; ') | Should -Be 'TEST_PLACEHOLDER_ROW (5 assigned)'
        # CONTROL: the same SKU priced above zero is silent, so the VALUE decided it.
        $priced = Invoke-PcCoverage -Skus @($sku) -Prices (New-PcPrices @{ TEST_PLACEHOLDER_ROW = [decimal]1.00 })
        $priced.Gaps.Count | Should -Be 0
    }

    It 'The shipped placeholder row stays on the warning; Dynamics_365_Customer_Insights is a priced tenant subscription since 2026-10-12 and is on no list' {
        # M365SkuPricing.csv carried two rows at 0.00 with no figure behind them: MCOPSTNC
        # (communications credit) and Dynamics_365_Customer_Insights (274-UnattendedRpaReview calls
        # it unverified). The old warning named both -- silencing them would hide understated
        # spend. The Entra Suite Step-Up (232-EntraSuiteOverlap, BF-034) was a third placeholder
        # until 2026-10-11, when it was priced at 7.80, and DYN365_BUSINESS_MARKETING's 0.00 row was
        # dropped the same day. On 2026-10-12 the owner priced the Customer Insights plan at its
        # per-tenant figure (1,473.00): it is a TENANT-LEVEL subscription, counted in the tenant's spend
        # (SummaryEngine), so it is neither a gap nor a Dynamics app the audit does not assess.
        # tests/NamesAndPrices.Tests.ps1 pins what each of the others reads as.
        $p = $script:pcSkuData.MonthlyPrices
        $p.ContainsKey('MCOPSTNC') | Should -BeTrue -Because 'non-vacuity: MCOPSTNC must still carry its 0.00 row'
        [decimal]$p['MCOPSTNC'] | Should -Be 0
        [decimal]$p['Dynamics_365_Customer_Insights'] | Should -Be 1473.00 -Because 'the owner priced it on 2026-10-12, so it is no placeholder'
        # AppliesTo 'User' on purpose: the catalogue's tenantLevelSkus list answers, not only the subscription's flag.
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'MCOPSTNC' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'Dynamics_365_Customer_Insights' -Consumed 1 -Prepaid 1)
        ) -Prices $p
        ($r.Gaps -join '; ')         | Should -Be 'MCOPSTNC (2 assigned)'
        $r.NotAssessed.Count         | Should -Be 0
        $r.CountedNotAssessed.Count  | Should -Be 0 -Because 'a tenant-level plan is counted in the tenant spend, not as a Dynamics app licence'
        $r.TenantLevelUnpriced.Count | Should -Be 0
    }

    It 'A verified-free licence is silent with its 0.00 row, and is a gap (or not assessed) without it' {
        $skus = @(
            (New-PcSku -Part 'POWERAPPS_INDIVIDUAL_USER' -Consumed 0 -Prepaid 500)
            (New-PcSku -Part 'PROJECT_MADEIRA_PREVIEW_IW_SKU' -Consumed 0 -Prepaid 500)
            (New-PcSku -Part 'd365_marketing_user' -Consumed 6 -Prepaid 20)
        )
        $withRows = Invoke-PcCoverage -Skus $skus -Prices (New-PcPrices @{ POWERAPPS_INDIVIDUAL_USER = [decimal]0.00; PROJECT_MADEIRA_PREVIEW_IW_SKU = [decimal]0.00; D365_MARKETING_USER = [decimal]0.00 })
        $withRows.Gaps.Count        | Should -Be 0 -Because ($withRows.Gaps -join '; ')
        $withRows.NotAssessed.Count | Should -Be 0 -Because ($withRows.NotAssessed -join '; ')
        # CONTROL: without its row nothing puts the licence in FreeSkuSet, so the scenarios read it
        # as paid and the warning must say so. The Marketing licence takes the Dynamics route.
        $noRows = Invoke-PcCoverage -Skus $skus -Prices (New-PcPrices)
        ($noRows.Gaps -join '; ')        | Should -Be 'POWERAPPS_INDIVIDUAL_USER (0 assigned); PROJECT_MADEIRA_PREVIEW_IW_SKU (0 assigned)'
        ($noRows.NotAssessed -join '; ') | Should -Be 'd365_marketing_user (6 assigned)'
    }

    It 'A tenant-level (Company) SKU with no price is not a gap -- it enters no per-user cost and no unassigned-seat waste' {
        $tenantSku = New-PcSku -Part 'TEST_TENANT_CAPACITY' -Consumed 0 -Prepaid 1 -AppliesTo 'Company'
        $r = Invoke-PcCoverage -Skus @($tenantSku) -Prices (New-PcPrices)
        $r.Gaps.Count        | Should -Be 0
        $r.NotAssessed.Count | Should -Be 0
        # CONTROL: the same SKU applied to users is a gap -- and so is one whose AppliesTo was
        # never read: an absent value is not 'Company'.
        $userSku = New-PcSku -Part 'TEST_TENANT_CAPACITY' -Consumed 0 -Prepaid 1 -AppliesTo 'User'
        ((Invoke-PcCoverage -Skus @($userSku) -Prices (New-PcPrices)).Gaps -join '; ') | Should -Be 'TEST_TENANT_CAPACITY (0 assigned)'
        $unread = New-PcSku -Part 'TEST_APPLIES_TO_UNREAD' -Consumed 2 -Prepaid 2 -AppliesTo $null
        ((Invoke-PcCoverage -Skus @($unread) -Prices (New-PcPrices)).Gaps -join '; ') | Should -Be 'TEST_APPLIES_TO_UNREAD (2 assigned)'
    }

    It 'A paid Dynamics 365 app with no price is not assessed, not a gap (all four prefixes, any case)' {
        $skus = @(
            (New-PcSku -Part 'DYN365_ENTERPRISE_SALES' -Consumed 3 -Prepaid 3)
            (New-PcSku -Part 'd365_test_app' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'Dynamics_365_Test_App' -Consumed 1 -Prepaid 1)
            (New-PcSku -Part 'CRMSTANDARD' -Consumed 4 -Prepaid 4)
            # The catalogue spells seven Dynamics part numbers DYNAMICS_365_ in upper case.
            (New-PcSku -Part 'DYNAMICS_365_TEST_UPPER' -Consumed 1 -Prepaid 1)
        )
        $r = Invoke-PcCoverage -Skus $skus -Prices (New-PcPrices)
        $r.Gaps.Count | Should -Be 0 -Because ($r.Gaps -join '; ')
        ($r.NotAssessed -join '; ') | Should -Be 'DYN365_ENTERPRISE_SALES (3 assigned); d365_test_app (2 assigned); Dynamics_365_Test_App (1 assigned); CRMSTANDARD (4 assigned); DYNAMICS_365_TEST_UPPER (1 assigned)'
    }

    It 'The Dynamics test reads the part number from its start: a look-alike and a Dynamics product under another spelling stay gaps, a priced Dynamics app is neither' {
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'TEST_DYN365_LOOKALIKE' -Consumed 4 -Prepaid 4)
            (New-PcSku -Part 'GUIDES_USER' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'DYN365_TEST_PRICED' -Consumed 5 -Prepaid 5)
        ) -Prices (New-PcPrices @{ DYN365_TEST_PRICED = [decimal]40.00 })
        ($r.Gaps -join '; ') | Should -Be 'TEST_DYN365_LOOKALIKE (4 assigned); GUIDES_USER (2 assigned)'
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'Still skips the known-free pattern (any case), a trial name, a trial service plan and a SKU with no units' {
        # WINDOWS_STORE and STREAM are caught by the known-free pattern alone -- neither matches
        # the trial-name test -- so every arm below has a SKU that only it skips.
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'WINDOWS_STORE' -Consumed 40 -Prepaid 10000)
            (New-PcSku -Part 'stream' -Consumed 3 -Prepaid 3)
            (New-PcSku -Part 'TEST_SKU_TRIAL' -Consumed 1 -Prepaid 25)
            (New-PcSku -Part 'TEST_PLAN_TAGGED_SKU' -Consumed 1 -Prepaid 25 -PlanAppliesTo @('User', 'Trial'))
            (New-PcSku -Part 'TEST_NO_UNITS' -Consumed 0 -Prepaid 0)
        ) -Prices (New-PcPrices)
        $r.Gaps.Count        | Should -Be 0 -Because ($r.Gaps -join '; ')
        $r.NotAssessed.Count | Should -Be 0
    }

    It 'A SKU whose only units are in the warning state still has units, so it can be a gap' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_WARNING_ONLY' -Consumed 0 -Prepaid 0 -Warning 5) -Prices (New-PcPrices)
        ($r.Gaps -join '; ') | Should -Be 'TEST_WARNING_ONLY (0 assigned)'
    }

    It 'Part-number hygiene: padding and zero-width characters neither hide a price row nor reach the text, and a blank name is no SKU' {
        # The per-user path trims every part number (UserContext splits the licence list and
        # trims each entry before the cost and the scenarios read it), so a padded spelling of a
        # priced SKU is priced there -- the warning reads it the same way (round-3 review).
        $zw = [string][char]0x200B
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part '  TEST_PADDED_PRICED  ' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part ('TEST_ZW_PRICED' + $zw) -Consumed 3 -Prepaid 3)
            (New-PcSku -Part ('TEST_UNPRICED_ZW' + $zw) -Consumed 2 -Prepaid 2)
            (New-PcSku -Part '   ' -Consumed 1 -Prepaid 1)
            (New-PcSku -Part '' -Consumed 1 -Prepaid 1)
        ) -Prices (New-PcPrices @{ TEST_PADDED_PRICED = [decimal]5.00; TEST_ZW_PRICED = [decimal]5.00 })
        $r.Gaps.Count | Should -Be 1 -Because ($r.Gaps -join '; ')
        $r.Gaps[0] | Should -BeExactly 'TEST_UNPRICED_ZW (2 assigned)'
        # Ordinal check: a culture-aware comparison ignores U+200B, so Should -Be alone cannot see it.
        $r.Gaps[0].IndexOf([char]0x200B) | Should -Be -1
        $r.NotAssessed.Count | Should -Be 0
        # Parity with the money path, on a real priced SKU: the warning is silent on a
        # zero-width spelling in parity with Get-SkuMonthlyPrice, which prices it (its zero-width retry
        # used to be dead; no run reached it, since Get-TenantSkuInventory strips the characters).
        $priced = Get-SkuMonthlyPrice ('SPB' + $zw)
        $priced | Should -BeGreaterThan 0
        $priced | Should -Be (Get-SkuMonthlyPrice 'SPB')
        (Invoke-PcCoverage -Skus @(New-PcSku -Part ('SPB' + $zw) -Consumed 2 -Prepaid 2) -Prices $script:pcSkuData.MonthlyPrices).Gaps.Count | Should -Be 0
        # A padded known-free or Dynamics spelling is classified by its trimmed form too.
        $p = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part '  WINDOWS_STORE' -Consumed 4 -Prepaid 4)
            (New-PcSku -Part ' DYN365_TEST_PADDED ' -Consumed 2 -Prepaid 2)
        ) -Prices (New-PcPrices)
        $p.Gaps.Count | Should -Be 0 -Because ($p.Gaps -join '; ')
        ($p.NotAssessed -join '; ') | Should -BeExactly 'DYN365_TEST_PADDED (2 assigned)'
    }

    It 'An unread price list (null or empty) prices nothing and supports no not-assessed claim: every paid SKU is a gap, a Dynamics app included' {
        $skus = @(
            (New-PcSku -Part 'SPB' -Consumed 12 -Prepaid 15)
            (New-PcSku -Part 'DYN365_ENTERPRISE_SALES' -Consumed 3 -Prepaid 3)
        )
        foreach ($unread in @($null, @{})) {
            $r = Invoke-PcCoverage -Skus $skus -Prices $unread
            ($r.Gaps -join '; ') | Should -Be 'SPB (12 assigned); DYN365_ENTERPRISE_SALES (3 assigned)'
            $r.NotAssessed.Count | Should -Be 0
        }
        # CONTROL: the same Dynamics app against a read list is not assessed.
        ((Invoke-PcCoverage -Skus @($skus[1]) -Prices (New-PcPrices)).NotAssessed -join '; ') | Should -Be 'DYN365_ENTERPRISE_SALES (3 assigned)'
    }

    It 'A price value that does not convert is no price: the SKU stays a gap, and nothing throws' {
        $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_BAD_PRICE' -Consumed 2 -Prepaid 2) -Prices (New-PcPrices @{ TEST_BAD_PRICE = 'n/a' })
        ($r.Gaps -join '; ') | Should -Be 'TEST_BAD_PRICE (2 assigned)'
    }

    It 'The eight SKUs a 2026-10-01 run flagged leave no gap against the shipped catalogue; the three Dynamics 365 apps are priced for spend and not assessed (2026-10-12)' {
        # The part numbers are the run's; every seat count is invented.
        $skus = @(
            (New-PcSku -Part 'DYN365_BUSCENTRAL_ESSENTIAL' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'PROJECT_MADEIRA_PREVIEW_IW_SKU' -Consumed 0 -Prepaid 500)
            (New-PcSku -Part 'DYN365_ENTERPRISE_SALES' -Consumed 3 -Prepaid 3)
            (New-PcSku -Part 'Dynamics_365_Customer_Insights_Attach_New' -Consumed 0 -Prepaid 1 -AppliesTo 'Company')
            (New-PcSku -Part 'POWERAPPS_INDIVIDUAL_USER' -Consumed 0 -Prepaid 500)
            (New-PcSku -Part 'MICROSOFT_365_COPILOT_FOR_BUSINESS' -Consumed 4 -Prepaid 5)
            (New-PcSku -Part 'D365_MARKETING_USER' -Consumed 6 -Prepaid 20)
            (New-PcSku -Part 'DYN365_BUSCENTRAL_TEAM_MEMBER' -Consumed 8 -Prepaid 10)
        )
        $r = Invoke-PcCoverage -Skus $skus -Prices $script:pcSkuData.MonthlyPrices
        $r.Gaps.Count | Should -Be 0 -Because ($r.Gaps -join '; ')
        # 2026-10-12: the owner priced the three Dynamics apps (69.30, 91.00, 6.90), so they left NotAssessed for the line of their
        # own: counted in the spend, booked by no card. The Customer Insights attach (Company) is priced too and is on no list.
        $r.NotAssessed.Count | Should -Be 0 -Because ($r.NotAssessed -join '; ')
        ($r.CountedNotAssessed -join '; ') | Should -Be 'DYN365_BUSCENTRAL_ESSENTIAL (2 assigned); DYN365_ENTERPRISE_SALES (3 assigned); DYN365_BUSCENTRAL_TEAM_MEMBER (8 assigned)'
        $r.TenantLevelUnpriced.Count | Should -Be 0
    }

    It 'The catalogue rows behind that result: every verified-free licence has its 0.00 row, both Copilot Business spellings carry one price, the paid Dynamics apps carry the owner-approved prices (2026-10-12)' {
        $script:pcErrors.Count | Should -Be 0 -Because 'an AST pin on a file that does not parse proves nothing'
        $script:pcCoverageFn | Should -Not -BeNullOrEmpty
        # The verified-free list exactly as the function declares it.
        $assign = $script:pcCoverageFn.Body.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$verifiedFree' }, $true)
        $assign | Should -Not -BeNullOrEmpty
        $listed = @($assign.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $listed.Count | Should -Be 3 -Because 'non-vacuity: the three licences verified free on 2026-10-01'
        $p = $script:pcSkuData.MonthlyPrices
        foreach ($free in $listed) {
            Test-SkuKnown $free | Should -BeTrue -Because "$free must be a catalogue partnumber"
            $p.ContainsKey($free) | Should -BeTrue -Because "$free needs its explicit row -- the list silences only a 0.00 row"
            [decimal]$p[$free] | Should -Be 0 -Because "$free is free -- a list price would book its unused seats as waste"
            $script:pcSkuData.FreeSkuSet.Contains($free) | Should -BeTrue
        }
        [decimal]$p['MICROSOFT_365_COPILOT_FOR_BUSINESS'] | Should -BeGreaterThan 0
        [decimal]$p['MICROSOFT_365_COPILOT_FOR_BUSINESS'] | Should -Be ([decimal]$p['Microsoft_365_Copilot_Business']) -Because 'one product under two String IDs carries one price'
        # Priced since 2026-10-12 (they were unpriced because the audit has no Dynamics usage data, and a price in the per-user cost
        # would let a card that rests on Microsoft 365 activity alone book it). Build-UserContext now keeps a Dynamics app licence's
        # price out of AnnualCost (UnassessedAnnualCost), so the price is counted in the spend and booked by no card.
        $dynamicsApproved = [ordered]@{ DYN365_ENTERPRISE_SALES = 91.00d; DYN365_BUSCENTRAL_ESSENTIAL = 69.30d; DYN365_BUSCENTRAL_TEAM_MEMBER = 6.90d }
        foreach ($paid in $dynamicsApproved.Keys) {
            $p.ContainsKey($paid) | Should -BeTrue -Because "$paid is priced"
            [decimal]$p[$paid] | Should -Be $dynamicsApproved[$paid]
        }
    }

    It 'A Dynamics 365 app with a price is counted for spend and not assessed; one without stays not assessed; neither is a gap (2026-10-12)' {
        $skus = @(
            (New-PcSku -Part 'DYN365_TEST_PRICED' -Consumed 5 -Prepaid 5)
            (New-PcSku -Part 'D365_TEST_UNPRICED' -Consumed 2 -Prepaid 2)
            (New-PcSku -Part 'dynamics_365_test_priced_lower' -Consumed 1 -Prepaid 1)
            (New-PcSku -Part 'CRMSTANDARD' -Consumed 3 -Prepaid 3)
        )
        $r = Invoke-PcCoverage -Skus $skus -Prices (New-PcPrices @{ DYN365_TEST_PRICED = [decimal]40.00; dynamics_365_test_priced_lower = [decimal]9.00 })
        $r.Gaps.Count | Should -Be 0 -Because ($r.Gaps -join '; ')
        ($r.CountedNotAssessed -join '; ') | Should -Be 'DYN365_TEST_PRICED (5 assigned); dynamics_365_test_priced_lower (1 assigned)'
        ($r.NotAssessed -join '; ') | Should -Be 'D365_TEST_UNPRICED (2 assigned); CRMSTANDARD (3 assigned)'
        # CONTROL: a priced licence that is not a Dynamics app is on neither Dynamics list.
        $plain = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SPB' -Consumed 12 -Prepaid 15) -Prices (New-PcPrices)
        $plain.CountedNotAssessed.Count | Should -Be 0
        $plain.NotAssessed.Count | Should -Be 0
        # CONTROL: an unread price list prices nothing, so there is nothing to count (every paid SKU stays a gap).
        $unread = Invoke-PcCoverage -Skus @($skus[0]) -Prices $null
        $unread.CountedNotAssessed.Count | Should -Be 0
        ($unread.Gaps -join '; ') | Should -Be 'DYN365_TEST_PRICED (5 assigned)'
    }

    It 'A priced Dynamics plan the TENANT owns (Customer Insights, by the catalogue list or by AppliesTo Company) is on no Dynamics list; the same read on a user-level Dynamics app counts it' {
        $listed = Invoke-PcCoverage -Skus @(New-PcSku -Part 'DYN365_CUSTOMER_INSIGHTS_BASE' -Consumed 0 -Prepaid 1 -AppliesTo 'Company') -Prices $script:pcSkuData.MonthlyPrices
        $listed.CountedNotAssessed.Count | Should -Be 0
        $listed.NotAssessed.Count | Should -Be 0
        $listed.Gaps.Count | Should -Be 0
        # A Dynamics part number the catalogue does not list, flagged Company by Graph: tenant-level by the flag.
        $flagged = Invoke-PcCoverage -Skus @(New-PcSku -Part 'DYN365_TEST_TENANT_PLAN' -Consumed 0 -Prepaid 1 -AppliesTo 'Company') -Prices (New-PcPrices @{ DYN365_TEST_TENANT_PLAN = [decimal]500.00 })
        $flagged.CountedNotAssessed.Count | Should -Be 0 -Because 'AppliesTo Company makes it a tenant subscription'
        # CONTROL: the same part number and price applied to users is a Dynamics app licence counted for spend.
        $user = Invoke-PcCoverage -Skus @(New-PcSku -Part 'DYN365_TEST_TENANT_PLAN' -Consumed 2 -Prepaid 3 -AppliesTo 'User') -Prices (New-PcPrices @{ DYN365_TEST_TENANT_PLAN = [decimal]500.00 })
        ($user.CountedNotAssessed -join '; ') | Should -Be 'DYN365_TEST_TENANT_PLAN (2 assigned)'
    }

    It 'A tenant-level subscription with no price is named, no longer skipped in silence; a trial-looking one, a priced one and a user-level one are not (2026-10-12)' {
        $unpriced = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'TEST_CAPACITY_ADDON' -Consumed 0 -Prepaid 40 -AppliesTo 'Company')
            (New-PcSku -Part 'TEST_CAPACITY_WARNING' -Consumed 0 -Prepaid 0 -Warning 5 -AppliesTo 'Company')
        ) -Prices (New-PcPrices)
        ($unpriced.TenantLevelUnpriced -join '; ') | Should -Be 'TEST_CAPACITY_ADDON (40 unit(s)); TEST_CAPACITY_WARNING (5 unit(s))'
        $unpriced.Gaps.Count | Should -Be 0 -Because 'a tenant subscription is not a per-user pricing gap; it has its own line'
        # CONTROL: the same SKU applied to users is a gap, and a Company SKU with a price is on no list.
        ((Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_CAPACITY_ADDON' -Consumed 0 -Prepaid 40 -AppliesTo 'User') -Prices (New-PcPrices)).Gaps -join '; ') | Should -Be 'TEST_CAPACITY_ADDON (0 assigned)'
        (Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_CAPACITY_ADDON' -Consumed 0 -Prepaid 40 -AppliesTo 'Company') -Prices (New-PcPrices @{ TEST_CAPACITY_ADDON = [decimal]0.18 })).TenantLevelUnpriced.Count | Should -Be 0
        # A trial-looking tenant subscription, one with no units at all, and a known-free one (WINDOWS_STORE) stay silent.
        $silent = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'TEST_CAPACITY_TRIAL' -Consumed 0 -Prepaid 40 -AppliesTo 'Company')
            (New-PcSku -Part 'TEST_CAPACITY_EMPTY' -Consumed 0 -Prepaid 0 -AppliesTo 'Company')
            (New-PcSku -Part 'WINDOWS_STORE' -Consumed 0 -Prepaid 10000 -AppliesTo 'Company')
        ) -Prices (New-PcPrices)
        $silent.TenantLevelUnpriced.Count | Should -Be 0 -Because ($silent.TenantLevelUnpriced -join '; ')
    }

    It 'A part number the catalogue LISTS as tenant-level is a tenant subscription whatever AppliesTo says: it lands in TenantLevelUnpriced with its prepaid units, never in Gaps with a consumed count (2026-10-12)' {
        # The pricing coverage reads the predicate the spend, the pool and the inventory price share (Test-SkuIsTenantLevel), not the flag alone.
        # SHAREPOINTSTORAGE is on the catalogue's tenantLevelSkus list; the fixture flags it 'User' on purpose and the price list given has no row for it.
        $listed = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SHAREPOINTSTORAGE' -Consumed 0 -Prepaid 40 -AppliesTo 'User') -Prices (New-PcPrices)
        ($listed.TenantLevelUnpriced -join '; ') | Should -Be 'SHAREPOINTSTORAGE (40 unit(s))' -Because 'prepaid units, the way a tenant subscription is counted'
        $listed.Gaps.Count | Should -Be 0 -Because ($listed.Gaps -join '; ')
        # CONTROL: a part number the catalogue does not list, flagged User and unpriced, is a per-user gap with its consumed count.
        $plain = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_UNLISTED_ADDON' -Consumed 3 -Prepaid 40 -AppliesTo 'User') -Prices (New-PcPrices)
        $plain.TenantLevelUnpriced.Count | Should -Be 0
        ($plain.Gaps -join '; ') | Should -Be 'TEST_UNLISTED_ADDON (3 assigned)'
        # And a priced listed part number is on neither list.
        $priced = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SHAREPOINTSTORAGE' -Consumed 0 -Prepaid 40 -AppliesTo 'User') -Prices (New-PcPrices @{ SHAREPOINTSTORAGE = [decimal]0.18 })
        $priced.TenantLevelUnpriced.Count | Should -Be 0
        $priced.Gaps.Count | Should -Be 0
    }

    It 'Only an ENABLED tenant subscription is named, the way the executive summary counts one: a Warning or Suspended one is on neither list (2026-10-12)' {
        foreach ($state in @('Warning', 'Suspended', 'LockedOut', 'Deleted')) {
            $r = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_CAPACITY_ADDON' -Consumed 0 -Prepaid 40 -AppliesTo 'Company' -Status $state) -Prices (New-PcPrices)
            $r.TenantLevelUnpriced.Count | Should -Be 0 -Because "a $state subscription is not counted in the spend, so the console warning does not name it"
            $r.Gaps.Count | Should -Be 0 -Because "$state, flagged Company: not a per-user gap either"
        }
        # The same holds for a listed part number the flag does not mark.
        $listed = Invoke-PcCoverage -Skus @(New-PcSku -Part 'SHAREPOINTSTORAGE' -Consumed 0 -Prepaid 40 -AppliesTo 'User' -Status 'Warning') -Prices (New-PcPrices)
        $listed.TenantLevelUnpriced.Count | Should -Be 0
        $listed.Gaps.Count | Should -Be 0
        # CONTROL: the same subscription, Enabled, is named -- so the checks above are not vacuous.
        $enabled = Invoke-PcCoverage -Skus @(New-PcSku -Part 'TEST_CAPACITY_ADDON' -Consumed 0 -Prepaid 40 -AppliesTo 'Company') -Prices (New-PcPrices)
        ($enabled.TenantLevelUnpriced -join '; ') | Should -Be 'TEST_CAPACITY_ADDON (40 unit(s))'
    }

    It 'The Dataverse capacities are paid capacity, not free: neither verified-free pattern lists them, and an unpriced CDS_FILE_CAPACITY is named (2026-10-12)' {
        # Both copies of the pattern (this module's and the renewal-alert list in SummaryEngine) are read off disk as the regex LITERAL of the
        # assignment, and each Dataverse capacity is checked on its own with word boundaries. A pin on the three-name sequence the pattern
        # used to hold passes when a name comes back in another order or beside other names.
        foreach ($copy in @(@{ File = 'SkuInventory.psm1'; Variable = '$knownFreeRx' }, @{ File = 'SummaryEngine.psm1'; Variable = '$_knownFreeRx' })) {
            $literal = Get-PcRegexLiteral -Path "$PSScriptRoot\..\modules\$($copy.File)" -Variable $copy.Variable
            $literal | Should -Match '^\(\?i\)\^\(FLOW_FREE\|' -Because "non-vacuity: $($copy.File) holds the verified-free pattern"
            $literal | Should -Match '\bRMSBASIC\b' -Because "non-vacuity: the literal is the whole pattern of $($copy.File), a member from its middle is found"
            $literal | Should -Not -Match '\bCDS_FILE_CAPACITY\b' -Because "$($copy.File): the pattern no longer silences the file capacity (the owner priced it: 1.73 a GB a month)"
            $literal | Should -Not -Match '\bCDS_DB_CAPACITY\b' -Because "$($copy.File): nor the database capacity (34.70 a GB a month)"
        }
        # CONTROL: the check can fail -- a pattern with a capacity named in the middle of it, in any order, is caught.
        '(?i)^(FLOW_FREE|RMSBASIC|CDS_DB_CAPACITY|STREAM)' | Should -Match '\bCDS_DB_CAPACITY\b'
        '(?i)^(FLOW_FREE|STREAM|CDS_FILE_CAPACITY$)' | Should -Match '\bCDS_FILE_CAPACITY\b'
        # Behaviour: with the pattern gone an UNPRICED capacity subscription is no longer skipped as known-free. Both capacities are tenant-level --
        # the file capacity by the Graph flag, the database capacity by the catalogue's tenantLevelSkus list (the fixture flags it 'User' on purpose) --
        # so both are named with their prepaid units and neither is a per-user gap. (Before the pricing coverage read the shared predicate, the
        # database capacity landed in Gaps as 'CDS_DB_CAPACITY (3 assigned)', a consumed count for a subscription nobody is assigned.)
        $r = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'CDS_FILE_CAPACITY' -Consumed 0 -Prepaid 100 -AppliesTo 'Company')
            (New-PcSku -Part 'CDS_DB_CAPACITY' -Consumed 3 -Prepaid 100 -AppliesTo 'User')
        ) -Prices (New-PcPrices)
        ($r.TenantLevelUnpriced -join '; ') | Should -Be 'CDS_FILE_CAPACITY (100 unit(s)); CDS_DB_CAPACITY (100 unit(s))'
        $r.Gaps.Count | Should -Be 0 -Because ($r.Gaps -join '; ')
        # And with the shipped prices both are priced and silent.
        $priced = Invoke-PcCoverage -Skus @(
            (New-PcSku -Part 'CDS_FILE_CAPACITY' -Consumed 0 -Prepaid 100 -AppliesTo 'Company')
            (New-PcSku -Part 'CDS_DB_CAPACITY' -Consumed 0 -Prepaid 100 -AppliesTo 'Company')
        ) -Prices $script:pcSkuData.MonthlyPrices
        $priced.Gaps.Count | Should -Be 0
        $priced.TenantLevelUnpriced.Count | Should -Be 0
        [decimal]$script:pcSkuData.MonthlyPrices['CDS_FILE_CAPACITY'] | Should -Be 1.73
        [decimal]$script:pcSkuData.MonthlyPrices['CDS_DB_CAPACITY'] | Should -Be 34.70
    }

    It 'The Dynamics part-number pattern lives once, in Helpers'' Test-SkuIsUnassessedApp: Get-LoaPricingCoverage holds no copy and calls the predicate' {
        $script:pcErrors.Count | Should -Be 0
        $script:pcSkuInvText = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
        $body = $script:pcCoverageFn.Body.Extent.Text
        $body | Should -Not -Match 'dynamicsRx' -Because 'the pattern moved to Helpers'
        # No string of the function is a regex alternation naming a Dynamics 365 prefix (an AST walk, not a grep for one spelling of the old pattern).
        $strings = @($script:pcCoverageFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
        $strings.Count | Should -BeGreaterThan 8 -Because 'non-vacuity: the walk sees the string constants of the function'
        @($strings | Where-Object { ([string]$_.Value) -match '(?i)^D365_' }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: a Dynamics part number IS a string of the function (the verified-free list), which is why the finder needs the alternation too'
        @(Find-PcDynamicsAlternation -Ast $script:pcCoverageFn.Body).Count | Should -Be 0 -Because 'no second copy of the Dynamics pattern: Test-SkuIsUnassessedApp holds it once'
        # CONTROL: the finder sees a copy in any quoting, and leaves a plain part number alone.
        foreach ($copy in @("`$rx = [regex]'^(DYN365_|D365_|Dynamics_365_|CRM)'", '$rx = [regex]"^(dyn365_|crm)"', '$rx = "(?i)^(D365_|X)$suffix"', "`$one = 'D365_MARKETING_USER'")) {
            $synthetic = [System.Management.Automation.Language.Parser]::ParseInput($copy, [ref]$null, [ref]$null)
            $expected = if ($copy -like '*D365_MARKETING_USER*') { 0 } else { 1 }
            @(Find-PcDynamicsAlternation -Ast $synthetic).Count | Should -Be $expected -Because $copy
        }
        @($script:pcCoverageFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Test-SkuIsUnassessedApp' }, $true)).Count | Should -Be 2 -Because 'the priced and the unpriced route both ask it'
    }

    It 'Get-TenantSkuInventory hands Get-LoaPricingCoverage the tenant SKUs and the price list, then passes its result and the warning list to the report' {
        $script:pcErrors.Count | Should -Be 0 -Because 'an AST pin on a file that does not parse proves nothing'
        $script:pcInventoryFn | Should -Not -BeNullOrEmpty
        $argsOf = {
            param($call)
            $map = @{}
            $els = $call.CommandElements
            for ($i = 1; $i -lt $els.Count - 1; $i++) {
                if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i + 1] -is [System.Management.Automation.Language.VariableExpressionAst]) {
                    $map[$els[$i].ParameterName] = $els[$i + 1].VariablePath.UserPath -replace '^(?i:script|global|local|private|variable):', ''
                }
            }
            $map
        }
        $calls = @($script:pcInventoryFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaPricingCoverage' }, $true))
        $calls.Count | Should -Be 1
        $a = & $argsOf $calls[0]
        $a['SubscribedSkus'] | Should -Be 'subscribedSkus'
        $a['MonthlyPrices']  | Should -Be 'skuMonthlyPrices'
        # The call's result is assigned to a variable, and that variable is what the report reads.
        $assign = $calls[0].Parent
        while ($assign -and $assign -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { $assign = $assign.Parent }
        $assign | Should -Not -BeNullOrEmpty
        $resultVar = $assign.Left.VariablePath.UserPath
        $resultVar | Should -Not -BeNullOrEmpty
        $reports = @($script:pcInventoryFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Write-LoaPricingCoverageReport' }, $true))
        $reports.Count | Should -Be 1
        $b = & $argsOf $reports[0]
        $b['Coverage']        | Should -Be $resultVar
        $b['SkippedWarnings'] | Should -Be 'SkippedWarnings'
        # Both run on every call: they are top-level statements of the function body -- not
        # inside an if, a loop or a try (round-2 review: a dead branch passed the checks above) --
        # the assignment comes first, and nothing assigns the result again in between.
        $endBlock = $script:pcInventoryFn.Body.EndBlock
        $assign.Parent | Should -Be $endBlock
        # The call IS the assignment's right-hand side, not a branch inside it (an if-expression
        # or a ternary there passed the checks above -- round-3 review) and not the first stage
        # of a longer pipeline (`| Where-Object { $false }` passed a parent check -- round 4).
        $assign.Right | Should -BeOfType [System.Management.Automation.Language.PipelineAst]
        $assign.Right.PipelineElements.Count | Should -Be 1
        $assign.Right.PipelineElements[0] | Should -Be $calls[0]
        $reports[0].Parent.Parent | Should -Be $endBlock
        $assign.Extent.StartOffset | Should -BeLessThan $reports[0].Extent.StartOffset
        @($script:pcInventoryFn.Body.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq $resultVar
        }, $true)).Count | Should -Be 1
        # The report text lives in one place: no copy of either message is left in the caller.
        @($script:pcInventoryFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Write-Log', 'Write-Host') }, $true) |
            Where-Object { $_.Extent.Text -match 'Pricing (coverage )?gaps|Not assessed' }).Count | Should -Be 0
    }

    Context 'Write-LoaPricingCoverageReport -- what reaches the console, the log and the data-collection warnings' {
        It 'A gap is a yellow console line, a WARN log entry and one counted data-collection warning; nothing reads as not assessed' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                $cov = @{
                    Gaps        = [System.Collections.Generic.List[string]]@('TEST_GAP_A (2 assigned)', 'TEST_GAP_B (1 assigned)')
                    NotAssessed = [System.Collections.Generic.List[string]]::new()
                }
                Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '  Pricing gaps: 2 paid SKU(s) without a price in M365SkuPricing.csv' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    TEST_GAP_A (2 assigned)' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    TEST_GAP_B (1 assigned)' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 3 -Exactly
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -eq 'Pricing coverage gaps: TEST_GAP_A (2 assigned); TEST_GAP_B (1 assigned)' -and $Level -eq 'WARN' }
                Should -Invoke Write-Log -Times 1 -Exactly
                $warnings.Count | Should -Be 1
                $warnings[0] | Should -BeExactly '2 paid SKU(s) without a price in M365SkuPricing.csv'
            }
        }

        It 'A Dynamics app not assessed is a grey console line and an INFO log entry, never a WARN or a data-collection warning' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                $cov = @{
                    Gaps        = [System.Collections.Generic.List[string]]::new()
                    NotAssessed = [System.Collections.Generic.List[string]]@('DYN365_TEST_APP (3 assigned)')
                }
                Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '  Not assessed: 1 Dynamics 365 SKU(s) -- *' -and $ForegroundColor -eq 'DarkGray' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    DYN365_TEST_APP (3 assigned)' -and $ForegroundColor -eq 'DarkGray' }
                Should -Invoke Write-Host -Times 2 -Exactly
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -like 'Not assessed (Dynamics 365*): DYN365_TEST_APP (3 assigned)' -and $Level -notin @('WARN', 'ERROR', 'DEBUG') }
                Should -Invoke Write-Log -Times 1 -Exactly
                $warnings.Count | Should -Be 0
            }
        }

        It 'With both lists, each line carries only its own SKUs, so a swapped list cannot pass' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                $cov = @{
                    Gaps        = [System.Collections.Generic.List[string]]@('TEST_GAP_A (2 assigned)')
                    NotAssessed = [System.Collections.Generic.List[string]]@('DYN365_TEST_APP (3 assigned)', 'CRMSTANDARD (1 assigned)')
                }
                Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -eq 'Pricing coverage gaps: TEST_GAP_A (2 assigned)' -and $Level -eq 'WARN' }
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -like 'Not assessed (*): DYN365_TEST_APP (3 assigned); CRMSTANDARD (1 assigned)' -and $Level -notin @('WARN', 'ERROR', 'DEBUG') }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '  Pricing gaps: 1 paid SKU(s) without a price in M365SkuPricing.csv' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '  Not assessed: 2 Dynamics 365 SKU(s) -- *' }
                $warnings.Count | Should -Be 1
                $warnings[0] | Should -BeExactly '1 paid SKU(s) without a price in M365SkuPricing.csv'
            }
        }

        It 'A tenant-level subscription without a price is a yellow console line, a WARN log entry and one counted data-collection warning (2026-10-12)' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                $cov = @{
                    Gaps                = [System.Collections.Generic.List[string]]::new()
                    NotAssessed         = [System.Collections.Generic.List[string]]::new()
                    TenantLevelUnpriced = [System.Collections.Generic.List[string]]@('TEST_CAPACITY_A (40 unit(s))', 'TEST_CAPACITY_B (5 unit(s))')
                }
                Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '  Tenant-level subscription(s) without a price (not counted in spend): 2' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    TEST_CAPACITY_A (40 unit(s))' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    TEST_CAPACITY_B (5 unit(s))' -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Times 3 -Exactly
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -eq 'Tenant-level subscriptions without a price (not counted in spend): TEST_CAPACITY_A (40 unit(s)); TEST_CAPACITY_B (5 unit(s))' -and $Level -eq 'WARN' }
                Should -Invoke Write-Log -Times 1 -Exactly
                $warnings.Count | Should -Be 1
                $warnings[0] | Should -BeExactly '2 tenant-level subscription(s) without a price in M365SkuPricing.csv (not counted in spend)'
                # CONTROL: the same report without the list prints, logs and records nothing for it.
                $none = [System.Collections.Generic.List[string]]::new()
                { Write-LoaPricingCoverageReport -Coverage @{ Gaps = $null; NotAssessed = $null; TenantLevelUnpriced = $null } -SkippedWarnings $none } | Should -Not -Throw
                $none.Count | Should -Be 0
            }
        }

        It 'A priced Dynamics app is a grey console line and an INFO log entry of its own, never a WARN or a data-collection warning (2026-10-12)' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                $cov = @{
                    Gaps               = [System.Collections.Generic.List[string]]::new()
                    NotAssessed        = [System.Collections.Generic.List[string]]::new()
                    CountedNotAssessed = [System.Collections.Generic.List[string]]@('DYN365_TEST_APP (3 assigned)', 'CRMSTANDARD (1 assigned)')
                }
                Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '  Priced for spend, not assessed: 2 Dynamics 365 SKU(s) -- *' -and $ForegroundColor -eq 'DarkGray' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    DYN365_TEST_APP (3 assigned)' -and $ForegroundColor -eq 'DarkGray' }
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '    CRMSTANDARD (1 assigned)' -and $ForegroundColor -eq 'DarkGray' }
                Should -Invoke Write-Host -Times 3 -Exactly
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -like 'Priced for spend, not assessed (Dynamics 365*): DYN365_TEST_APP (3 assigned); CRMSTANDARD (1 assigned)' -and $Level -notin @('WARN', 'ERROR', 'DEBUG') }
                Should -Invoke Write-Log -Times 1 -Exactly
                $warnings.Count | Should -Be 0
            }
        }

        It 'Two empty lists -- or a list that is missing or null -- print, log and record nothing' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $warnings = [System.Collections.Generic.List[string]]::new()
                # @($null) is a one-element array, so a missing list must not read as "1 SKU".
                foreach ($cov in @(
                        @{ Gaps = [System.Collections.Generic.List[string]]::new(); NotAssessed = [System.Collections.Generic.List[string]]::new() }
                        @{ Gaps = $null; NotAssessed = $null }
                        @{ })) {
                    Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $warnings
                }
                Should -Invoke Write-Host -Times 0 -Exactly
                Should -Invoke Write-Log -Times 0 -Exactly
                $warnings.Count | Should -Be 0
            }
        }

        It 'Without a data-collection list the gap is still printed and logged, and nothing throws' {
            InModuleScope SkuInventory {
                Mock Write-Host { }
                Mock Write-Log { }
                $cov = @{ Gaps = [System.Collections.Generic.List[string]]@('TEST_GAP_A (2 assigned)'); NotAssessed = [System.Collections.Generic.List[string]]::new() }
                { Write-LoaPricingCoverageReport -Coverage $cov -SkippedWarnings $null } | Should -Not -Throw
                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -like 'Pricing coverage gaps:*' -and $Level -eq 'WARN' }
            }
        }
    }
}

Describe 'Disabled service plans -- the plan-name map and the per-user set (2026-10-01)' {
    # Get-LoaPlanNameToStringIdMap and Get-LoaUserDisabledPlanSet are the code
    # Get-TenantSkuInventory runs to build UserDisabledPlansMap, extracted so the seat sweep
    # resolves a grid seat's switched-off plans with the same code (tools/SeatSweep.Worker.ps1).
    # Both are module-private: per-It InModuleScope.
    It 'maps a plan name to the suiteIncludes token it reads as with _S_ folded and underscores dropped' {
        InModuleScope SkuInventory {
            $suites = @{ ROW = @('EXCHANGE_ARCHIVE', 'EXCHANGESTANDARD', 'MCOSTANDARD') }
            $map = Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE', 'EXCHANGE_S_STANDARD', 'MCOSTANDARD', 'ZZ_S_NOTHING', $null, '', 'EXCHANGE_S_ARCHIVE') -SuiteIncludes $suites
            $map['EXCHANGE_S_ARCHIVE'] | Should -Be 'EXCHANGE_ARCHIVE'
            $map['EXCHANGE_S_STANDARD'] | Should -Be 'EXCHANGESTANDARD'
            $map.ContainsKey('MCOSTANDARD') | Should -BeFalse -Because 'a plan named like a token is the token, it needs no alias'
            $map.ContainsKey('ZZ_S_NOTHING') | Should -BeFalse
            $map.Count | Should -Be 2
        }
    }
    It 'maps the Exchange Server archive plan to the archive token on the real catalogue' {
        InModuleScope SkuInventory -Parameters @{ Root = (Resolve-Path "$PSScriptRoot\..").Path } {
            param($Root)
            $suites = (Initialize-SkuData -ScriptRoot $Root).SuiteIncludes
            (Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE') -SuiteIncludes $suites)['EXCHANGE_S_ARCHIVE'] | Should -Be 'EXCHANGE_ARCHIVE'
        }
    }
    It 'adds each switched-off plan under its Microsoft name and its mapped token, from assignedLicenses as Graph returns them' {
        InModuleScope SkuInventory {
            $plans = @{ 'sku-ex' = @([PSCustomObject]@{ ServicePlanId = 'g-arch'; ServicePlanName = 'EXCHANGE_S_ARCHIVE' }, [PSCustomObject]@{ ServicePlanId = 'g-other'; ServicePlanName = 'OTHER_PLAN' }) }
            $set = Get-LoaUserDisabledPlanSet -AssignedLicenses @(@{ skuId = 'sku-ex'; disabledPlans = @('g-arch') }) -SkuIdToServicePlans $plans -PlanNameToStringId @{ 'EXCHANGE_S_ARCHIVE' = 'EXCHANGE_ARCHIVE' } -SkuIdToPartNumber @{ 'sku-ex' = 'SKU_EX' } -SuiteIncludes @{}
            # -is, not Should -BeOfType: a pipeline would enumerate the set into its strings.
            ($set -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            ((@($set) | Sort-Object) -join ';') | Should -BeExactly 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE'
            $set.Contains('exchange_archive') | Should -BeTrue -Because 'the scenarios test membership case-insensitively'
        }
    }
    It 'returns an empty set, never $null, when nothing is off or the licence is not one subscribedSkus lists' {
        InModuleScope SkuInventory {
            $plans = @{ 'sku-ex' = @([PSCustomObject]@{ ServicePlanId = 'g-arch'; ServicePlanName = 'EXCHANGE_S_ARCHIVE' }) }
            $cases = @(
                , @(@{ skuId = 'sku-ex'; disabledPlans = @() })
                , @(@{ skuId = 'sku-unknown'; disabledPlans = @('g-arch') })
                , @(@{ skuId = $null; disabledPlans = @('g-arch') })
            )
            foreach ($assigned in $cases) {
                $set = Get-LoaUserDisabledPlanSet -AssignedLicenses $assigned -SkuIdToServicePlans $plans -PlanNameToStringId @{ 'EXCHANGE_S_ARCHIVE' = 'EXCHANGE_ARCHIVE' } -SkuIdToPartNumber @{ 'sku-ex' = 'SKU_EX' } -SuiteIncludes @{}
                ($set -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
                $set.Count | Should -Be 0
            }
        }
    }
    It 'maps Exchange Online Archiving''s own plan to the archive token by an explicit entry' {
        # EXCHANGE_S_ARCHIVE_ADDON is the archive plan inside Business Premium, its no-Teams
        # editions and the archiving add-on (Microsoft Learn's service plan reference); folded,
        # it reads EXCHANGEARCHIVEADDON, which no catalogue token reads as.
        InModuleScope SkuInventory -Parameters @{ Root = (Resolve-Path "$PSScriptRoot\..").Path } {
            param($Root)
            $suites = (Initialize-SkuData -ScriptRoot $Root).SuiteIncludes
            # The helper's rule on a catalogue the test controls: the entry maps only to a token
            # the catalogue carries -- the same input with and without that token.
            (Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE_ADDON') -SuiteIncludes @{ ROW = @('EXCHANGE_ARCHIVE') })['EXCHANGE_S_ARCHIVE_ADDON'] | Should -Be 'EXCHANGE_ARCHIVE'
            (Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE_ADDON') -SuiteIncludes @{ ROW = @('EXCHANGESTANDARD') }).ContainsKey('EXCHANGE_S_ARCHIVE_ADDON') | Should -BeFalse -Because 'a catalogue without the token gets no entry'
            # And the shipped catalogue, which Get-TenantSkuInventory passes, carries the token.
            (Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE_ADDON') -SuiteIncludes $suites)['EXCHANGE_S_ARCHIVE_ADDON'] | Should -Be 'EXCHANGE_ARCHIVE' -Because 'the alias means something only while the shipped catalogue carries EXCHANGE_ARCHIVE'
            (Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ARCHIVE') -SuiteIncludes $suites).ContainsKey('EXCHANGE_S_ARCHIVE_ADDON') | Should -BeFalse -Because 'a tenant without the plan gets no entry'
        }
    }
    It 'adds the archive token only while no licence the user holds still provides it live, and every other token as it always did' {
        InModuleScope SkuInventory -Parameters @{ Root = (Resolve-Path "$PSScriptRoot\..").Path } {
            param($Root)
            $suites = (Initialize-SkuData -ScriptRoot $Root).SuiteIncludes
            # Each licence's plans by Microsoft name; ServicePlanId is the name (no GUIDs needed).
            $carried = @{
                'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON', 'AAD_PREMIUM')
                'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
                'EXCHANGEARCHIVE'       = @('EXCHANGE_S_ARCHIVE')
                'EXCHANGEENTERPRISE'    = @('EXCHANGE_S_ENTERPRISE')
                'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE')
                'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
                'EMS'                   = @('AAD_PREMIUM')
            }
            $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
            foreach ($lic in $carried.Keys) {
                $plans[$lic] = @(foreach ($n in $carried[$lic]) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } })
                $parts[$lic] = $lic
                foreach ($n in $carried[$lic]) { $names.Add($n) }
            }
            $map = Get-LoaPlanNameToStringIdMap -ServicePlanNames $names.ToArray() -SuiteIncludes $suites
            $cases = @(
                @{ Name = 'Business Premium alone, its archive off';           Expect = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'; Held = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                @{ Name = 'the add-on off beside a live Business Premium';     Expect = 'EXCHANGE_S_ARCHIVE_ADDON';                  Held = @{ SPB = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                @{ Name = 'Business Premium off beside a live add-on';         Expect = 'EXCHANGE_S_ARCHIVE_ADDON';                  Held = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON'); EXCHANGEARCHIVE_ADDON = @() } }
                @{ Name = 'Business Premium and the add-on both off';          Expect = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'; Held = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON'); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                @{ Name = 'the add-on off beside Exchange Online (Plan 2)';    Expect = 'EXCHANGE_S_ARCHIVE_ADDON';                  Held = @{ EXCHANGEENTERPRISE = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                @{ Name = 'the add-on off beside Office 365 E3';               Expect = 'EXCHANGE_S_ARCHIVE_ADDON';                  Held = @{ ENTERPRISEPACK = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                @{ Name = 'the Exchange Server archive off beside Plan 2';     Expect = 'EXCHANGE_S_ARCHIVE';                        Held = @{ EXCHANGEENTERPRISE = @(); EXCHANGEARCHIVE = @('EXCHANGE_S_ARCHIVE') } }
                @{ Name = 'the add-on off beside Plan 1, which has no archive'; Expect = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'; Held = @{ EXCHANGESTANDARD = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } }
                # The Exchange Server archive's plan maps to the token by name, but archives an
                # on-premises mailbox: it does not keep the cloud archive on.
                @{ Name = 'the add-on off beside Plan 1 and the Exchange Server archive'; Expect = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON'; Held = @{ EXCHANGESTANDARD = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON'); EXCHANGEARCHIVE = @() } }
                # Not the archive: the token enters whichever licence has the plan off, as before --
                # the set cannot say which, and withholding it flagged a live standalone for removal.
                @{ Name = 'a standalone Plan 1 off beside Business Premium';   Expect = 'EXCHANGE_S_STANDARD;EXCHANGESTANDARD';      Held = @{ SPB = @(); EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } }
                @{ Name = 'Business Premium''s own Exchange plan off beside a live standalone Plan 1'; Expect = 'EXCHANGE_S_STANDARD;EXCHANGESTANDARD'; Held = @{ SPB = @('EXCHANGE_S_STANDARD'); EXCHANGESTANDARD = @() } }
                @{ Name = 'Office 365 E3''s own Exchange plan off beside a live Plan 2'; Expect = 'EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE'; Held = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGEENTERPRISE = @() } }
                @{ Name = 'a plan named like a token enters as before';        Expect = 'AAD_PREMIUM';                               Held = @{ SPB = @(); EMS = @('AAD_PREMIUM') } }
            )
            foreach ($c in $cases) {
                $assigned = @(foreach ($lic in $c.Held.Keys) { @{ skuId = $lic; disabledPlans = @($c.Held[$lic]) } })
                $set = Get-LoaUserDisabledPlanSet -AssignedLicenses $assigned -SkuIdToServicePlans $plans -PlanNameToStringId $map -SkuIdToPartNumber $parts -SuiteIncludes $suites
                ((@($set) | Sort-Object) -join ';') | Should -BeExactly $c.Expect -Because $c.Name
            }
        }
    }
    It 'is what Get-TenantSkuInventory builds both maps with -- no copy of the normaliser is left inline' {
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\modules\SkuInventory.psm1").Path, [ref]$null, [ref]$errs)
        @($errs).Count | Should -Be 0 -Because 'a file with a syntax error still yields an AST'
        $inv = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true))
        $inv.Count | Should -Be 1
        # Each map is assigned straight from its helper, and each helper is fed the variables the
        # function builds -- not an empty literal standing in for one.
        $calls = @{}
        foreach ($a in $inv[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            if ($a.Left -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
            $cmd = @($a.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            if ($cmd.Count -eq 1) { $calls[$a.Left.VariablePath.UserPath] = $cmd[0] }
        }
        function Get-PinArgs($Cmd) {
            $bound = @{}
            $els = @($Cmd.CommandElements)
            for ($i = 1; $i -lt $els.Count - 1; $i++) {
                if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i + 1] -is [System.Management.Automation.Language.VariableExpressionAst]) {
                    $bound[$els[$i].ParameterName] = $els[$i + 1].VariablePath.UserPath
                }
            }
            return $bound
        }
        $calls['planNameToStringId'].GetCommandName() | Should -Be 'Get-LoaPlanNameToStringIdMap'
        $mapArgs = Get-PinArgs $calls['planNameToStringId']
        $mapArgs['ServicePlanNames'] | Should -Be 'tenantPlanNames'
        $mapArgs['SuiteIncludes'] | Should -Be 'suiteIncludes'
        $calls['disabledPlanSet'].GetCommandName() | Should -Be 'Get-LoaUserDisabledPlanSet'
        $setArgs = Get-PinArgs $calls['disabledPlanSet']
        $setArgs['AssignedLicenses'] | Should -Be 'assigned'
        $setArgs['SkuIdToServicePlans'] | Should -Be 'skuIdToServicePlans'
        $setArgs['PlanNameToStringId'] | Should -Be 'planNameToStringId'
        $setArgs['SkuIdToPartNumber'] | Should -Be 'skuIdToPartNumber'
        $setArgs['SuiteIncludes'] | Should -Be 'suiteIncludes'
        # The plan names are every subscribed SKU's ServicePlanName.
        $namesAssign = @($inv[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq 'tenantPlanNames' }, $true))
        $namesAssign.Count | Should -Be 1
        $members = @($namesAssign[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] }, $true) | ForEach-Object { $_.Member.Extent.Text })
        $members | Should -Contain 'ServicePlans'
        $members | Should -Contain 'ServicePlanName'
        # Every '_S_' fold in the module lives in the helper.
        $folds = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and $n.Operator -eq 'Ireplace' -and $n.Right.Extent.Text -match "^'_S_'" }, $true))
        $folds.Count | Should -Be 2 -Because 'the helper folds the plan name and the token'
        foreach ($f in $folds) {
            $p = $f.Parent
            while ($p -and $p -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $p = $p.Parent }
            $p.Name | Should -Be 'Get-LoaPlanNameToStringIdMap'
        }
    }
}

Describe 'Disabled service plans -- per held licence (2026-10-02)' {
    # Get-LoaUserLicenseOffTokenMap says WHICH licence has what switched off, which the flat set
    # cannot: 070 reads it so a suite's own switched-off plan stops making a live standalone
    # redundant. Module-private: per-It InModuleScope. Plans are named as Microsoft lists them
    # (Learn, "Product names and service plan identifiers for licensing"); ServicePlanId is the name.
    It 'lists, per licence, the switched-off plans and the tokens its row carries only through them' {
        InModuleScope SkuInventory -Parameters @{ Root = (Resolve-Path "$PSScriptRoot\..").Path } {
            param($Root)
            $suites = (Initialize-SkuData -ScriptRoot $Root).SuiteIncludes
            $carried = @{
                'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE')
                'SPE_E3'                = @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE')
                'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON', 'SHAREPOINTSTANDARD')
                'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
                'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
                'EXCHANGEENTERPRISE'    = @('EXCHANGE_S_ENTERPRISE')
                'EMS'                   = @('AAD_PREMIUM')
            }
            $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
            foreach ($lic in $carried.Keys) {
                $plans[$lic] = @(foreach ($n in $carried[$lic]) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } })
                $parts[$lic] = $lic
                foreach ($n in $carried[$lic]) { $names.Add($n) }
            }
            $map = Get-LoaPlanNameToStringIdMap -ServicePlanNames $names.ToArray() -SuiteIncludes $suites
            $cases = @(
                @{ Name = 'Office 365 E3''s Exchange plan off beside a live Plan 1'; Held = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGESTANDARD = @() }
                   Expect = @{ ENTERPRISEPACK = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE;EXCHANGESTANDARD' } }
                @{ Name = 'Microsoft 365 E3''s Exchange plan off';                  Held = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE') }
                   Expect = @{ SPE_E3 = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE;EXCHANGESTANDARD' } }
                @{ Name = 'Office 365 E3''s SharePoint plan off';                   Held = @{ ENTERPRISEPACK = @('SHAREPOINTENTERPRISE') }
                   Expect = @{ ENTERPRISEPACK = 'SHAREPOINTENTERPRISE;SHAREPOINTSTANDARD' } }
                @{ Name = 'a standalone Plan 1 off beside a live Office 365 E3';   Held = @{ ENTERPRISEPACK = @(); EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
                   Expect = @{ EXCHANGESTANDARD = 'EXCHANGE_S_STANDARD;EXCHANGESTANDARD' } }
                @{ Name = 'a standalone Plan 2 off: its archive goes with its mailbox plan'; Held = @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
                   Expect = @{ EXCHANGEENTERPRISE = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE' } }
                @{ Name = 'Business Premium''s archive off beside a live add-on';  Held = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON'); EXCHANGEARCHIVE_ADDON = @() }
                   Expect = @{ SPB = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON' } }
                @{ Name = 'the add-on off beside a live Business Premium';         Held = @{ SPB = @(); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
                   Expect = @{ EXCHANGEARCHIVE_ADDON = 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON' } }
                # Business Premium's archive is a plan of its own: its mailbox plan off leaves it on.
                @{ Name = 'Business Premium''s Exchange plan off';                 Held = @{ SPB = @('EXCHANGE_S_STANDARD') }
                   Expect = @{ SPB = 'EXCHANGE_S_STANDARD;EXCHANGESTANDARD' } }
                @{ Name = 'a plan named like a token is its own token';            Held = @{ EMS = @('AAD_PREMIUM') }
                   Expect = @{ EMS = 'AAD_PREMIUM' } }
                @{ Name = 'nothing switched off';                                  Held = @{ ENTERPRISEPACK = @(); EXCHANGESTANDARD = @() }
                   Expect = @{} }
            )
            foreach ($c in $cases) {
                $assigned = @(foreach ($lic in $c.Held.Keys) { @{ skuId = $lic; disabledPlans = @($c.Held[$lic]) } })
                $byLicense = Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assigned -SkuIdToServicePlans $plans -PlanNameToStringId $map -SkuIdToPartNumber $parts -SuiteIncludes $suites
                (@($byLicense.Keys) | Sort-Object) -join ';' | Should -BeExactly ((@($c.Expect.Keys) | Sort-Object) -join ';') -Because "$($c.Name): only the licence with the plan off has an entry"
                foreach ($lic in $c.Expect.Keys) {
                    ($byLicense[$lic] -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because $c.Name
                    ((@($byLicense[$lic]) | Sort-Object) -join ';') | Should -BeExactly $c.Expect[$lic] -Because $c.Name
                }
            }
        }
    }
    It 'keeps a carried token provided while a live plan of the same licence maps to it' {
        # A catalogue the test controls: the same row with and without an archive plan of its own.
        InModuleScope SkuInventory {
            $suites = @{ BIG = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGE_ARCHIVE'); BIGARCH = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGE_ARCHIVE') }
            $plans = @{
                BIG     = @([PSCustomObject]@{ ServicePlanId = 'EXCHANGE_S_ENTERPRISE'; ServicePlanName = 'EXCHANGE_S_ENTERPRISE' })
                BIGARCH = @([PSCustomObject]@{ ServicePlanId = 'EXCHANGE_S_ENTERPRISE'; ServicePlanName = 'EXCHANGE_S_ENTERPRISE' }, [PSCustomObject]@{ ServicePlanId = 'EXCHANGE_S_ARCHIVE_ADDON'; ServicePlanName = 'EXCHANGE_S_ARCHIVE_ADDON' })
            }
            $parts = @{ BIG = 'BIG'; BIGARCH = 'BIGARCH' }
            $map = Get-LoaPlanNameToStringIdMap -ServicePlanNames @('EXCHANGE_S_ENTERPRISE', 'EXCHANGE_S_ARCHIVE_ADDON') -SuiteIncludes $suites
            $big = Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = 'BIG'; disabledPlans = @('EXCHANGE_S_ENTERPRISE') }) -SkuIdToServicePlans $plans -PlanNameToStringId $map -SkuIdToPartNumber $parts -SuiteIncludes $suites
            ((@($big['BIG']) | Sort-Object) -join ';') | Should -BeExactly 'EXCHANGE_ARCHIVE;EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE;EXCHANGESTANDARD' -Because 'CONTROL: without a plan of its own the archive rides on the mailbox plan'
            $own = Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = 'BIGARCH'; disabledPlans = @('EXCHANGE_S_ENTERPRISE') }) -SkuIdToServicePlans $plans -PlanNameToStringId $map -SkuIdToPartNumber $parts -SuiteIncludes $suites
            ((@($own['BIGARCH']) | Sort-Object) -join ';') | Should -BeExactly 'EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE;EXCHANGESTANDARD' -Because 'the licence''s own archive plan is still on'
            $both = Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = 'BIGARCH'; disabledPlans = @('EXCHANGE_S_ENTERPRISE', 'EXCHANGE_S_ARCHIVE_ADDON') }) -SkuIdToServicePlans $plans -PlanNameToStringId $map -SkuIdToPartNumber $parts -SuiteIncludes $suites
            ((@($both['BIGARCH']) | Sort-Object) -join ';') | Should -BeExactly 'EXCHANGE_ARCHIVE;EXCHANGE_S_ARCHIVE_ADDON;EXCHANGE_S_ENTERPRISE;EXCHANGEENTERPRISE;EXCHANGESTANDARD'
        }
    }
    It 'keeps a token provided while another live plan of the same licence maps to it' {
        InModuleScope SkuInventory {
            $plans = @{ 'sku-x' = @([PSCustomObject]@{ ServicePlanId = 'g-a'; ServicePlanName = 'PLAN_A' }, [PSCustomObject]@{ ServicePlanId = 'g-b'; ServicePlanName = 'PLAN_B' }) }
            $byLicense = Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = 'sku-x'; disabledPlans = @('g-a') }) -SkuIdToServicePlans $plans -PlanNameToStringId @{ PLAN_A = 'TOK'; PLAN_B = 'TOK' } -SkuIdToPartNumber @{ 'sku-x' = 'SKU_X' } -SuiteIncludes @{}
            ((@($byLicense['SKU_X']) | Sort-Object) -join ';') | Should -BeExactly 'PLAN_A'
            $bothOff = Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = 'sku-x'; disabledPlans = @('g-a', 'g-b') }) -SkuIdToServicePlans $plans -PlanNameToStringId @{ PLAN_A = 'TOK'; PLAN_B = 'TOK' } -SkuIdToPartNumber @{ 'sku-x' = 'SKU_X' } -SuiteIncludes @{}
            ((@($bothOff['SKU_X']) | Sort-Object) -join ';') | Should -BeExactly 'PLAN_A;PLAN_B;TOK' -Because 'CONTROL: with both plans off the token is off'
        }
    }
    It 'returns an empty map, never $null, when nothing is off or the licence is not one subscribedSkus lists' {
        InModuleScope SkuInventory {
            $plans = @{ 'sku-ex' = @([PSCustomObject]@{ ServicePlanId = 'g-arch'; ServicePlanName = 'EXCHANGE_S_ARCHIVE' }) }
            $cases = @(
                , @(@{ skuId = 'sku-ex'; disabledPlans = @() })
                , @(@{ skuId = 'sku-unknown'; disabledPlans = @('g-arch') })
                , @(@{ skuId = $null; disabledPlans = @('g-arch') })
            )
            foreach ($assigned in $cases) {
                $byLicense = Get-LoaUserLicenseOffTokenMap -AssignedLicenses $assigned -SkuIdToServicePlans $plans -PlanNameToStringId @{ 'EXCHANGE_S_ARCHIVE' = 'EXCHANGE_ARCHIVE' } -SkuIdToPartNumber @{ 'sku-ex' = 'SKU_EX' } -SuiteIncludes @{}
                ($byLicense -is [hashtable]) | Should -BeTrue
                $byLicense.Count | Should -Be 0
            }
        }
    }
    It 'is what Get-TenantSkuInventory builds the per-licence map with, and what it returns and the audit hands the scenarios' {
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\modules\SkuInventory.psm1").Path, [ref]$null, [ref]$errs)
        @($errs).Count | Should -Be 0
        $inv = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TenantSkuInventory' }, $true))
        $inv.Count | Should -Be 1
        $assigns = @($inv[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq 'licenseOffTokens' }, $true))
        $assigns.Count | Should -Be 1
        $cmd = @($assigns[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
        $cmd.Count | Should -Be 1
        $cmd[0].GetCommandName() | Should -Be 'Get-LoaUserLicenseOffTokenMap'
        $bound = @{}
        $els = @($cmd[0].CommandElements)
        for ($i = 1; $i -lt $els.Count - 1; $i++) {
            if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i + 1] -is [System.Management.Automation.Language.VariableExpressionAst]) { $bound[$els[$i].ParameterName] = $els[$i + 1].VariablePath.UserPath }
        }
        $bound['AssignedLicenses'] | Should -Be 'assigned'
        $bound['SkuIdToServicePlans'] | Should -Be 'skuIdToServicePlans'
        $bound['PlanNameToStringId'] | Should -Be 'planNameToStringId'
        $bound['SkuIdToPartNumber'] | Should -Be 'skuIdToPartNumber'
        $bound['SuiteIncludes'] | Should -Be 'suiteIncludes'
        # Stored per user, and returned under the key the audit copies into the tenant context.
        $stores = @($inv[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$userLicenseOffTokensMap[$upnKey]' -and $n.Right.Extent.Text -eq '$licenseOffTokens' }, $true))
        $stores.Count | Should -Be 1
        $ret = @($inv[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] -and @($n.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'UserLicenseOffTokensMap' }).Count -eq 1 }, $true))
        $ret.Count | Should -Be 1
        $pair = @($ret[0].KeyValuePairs | Where-Object { $_.Item1.Extent.Text -eq 'UserLicenseOffTokensMap' })[0]
        $pair.Item2.Extent.Text | Should -Be '$userLicenseOffTokensMap'
        $main = Get-Content -Raw (Resolve-Path "$PSScriptRoot\..\M365-LOA-v08.ps1").Path
        $main | Should -Match '(?m)^\s*UserLicenseOffTokensMap\s*=\s*\$SkuInventoryData\.UserLicenseOffTokensMap\s*$'
    }
}
