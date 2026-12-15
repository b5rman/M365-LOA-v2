# CatalogueLearnRows.Tests.ps1 -- four catalogue rows checked against Microsoft Learn (2026-10-03).
#
# Every suiteIncludes row in M365SkuData.json was cross-checked against Microsoft Learn's "Product
# names and service plan identifiers for licensing" (page updated 2026-09-29). Four disagreements,
# each measured with tools/Invoke-SeatSweep.ps1 and decided by the owner on 2026-10-03:
#   1. Teams Rooms Pro, Teams Rooms Premium and Teams Rooms Standard carry NO Exchange plan -- Learn's
#      service plan reference, and the service plan comparison on Microsoft's Teams Rooms licensing
#      pages (current and legacy), list none. Their rows carried Exchange Online (Plan 1), (Plan 2)
#      and archiving, so 160 read a Teams Rooms licence as the survivor supplying a room's Exchange
#      rights and 070 called a standalone Exchange plan beside one redundant.
#   2. Microsoft 365 Business Premium Donation carries all 55 of Business Premium's service plans
#      (same plan IDs) plus two that no catalogue token represents. It had a name and no row. It gets
#      Business Premium's row -- and, by decision, NO alias to Business Premium (it has no price, so
#      an alias would make every Business Premium family read treat it as a paid seat) and NO 100 GB
#      mailbox-quota override (no Microsoft page confirms that mailbox size for this licence).
#   3. Microsoft 365 Security and Compliance for Firstline Workers carries Entra ID P2, Defender for
#      Identity and Defender for Cloud Apps (Learn), as its F5 Security + Compliance sibling's row
#      already said. Its row lacked all three. It has no capability profile, so the Entra ID P2
#      bundler check (Helpers' Test-SkuBundlesEntraP2) now also reads a spelling's own row when its
#      profile names no Entra tier -- otherwise 070 removed a standalone P2 beside the add-on while
#      200 downgraded the same P2.
#   4. Microsoft Purview Suite FLW and Microsoft Purview Suite for Business are not on Learn's
#      service plan reference at all. The Purview service description gives "Microsoft Purview Suite
#      ... FLW" archive-mailbox RIGHTS, but that list is not a plan list (it names Microsoft Purview
#      Suite too, whose Learn plan list -- String ID INFORMATION_PROTECTION_COMPLIANCE -- carries no
#      archive plan), so the Business suite's row gains no archive token until Microsoft publishes a
#      plan list. 2026-10-14: the Purview Suite FLW is Microsoft 365 F5 Compliance renamed (Microsoft's
#      Modern Work Plan Comparison, publish date 1 October 2026, lists Purview Suite FLW where F5
#      Compliance stood and no F5 Compliance anywhere; the Purview service description carries only the
#      new name), and F5 Compliance's Learn plan list has the archive plan, so the FLW row carries
#      F5 Compliance's archive token. The catalogue's PURVIEW_SUITE_FLW part number is on no Microsoft
#      page, so its price row is gone: it reads as paid at an unknown price until Microsoft lists it.
#
# The first Describe reads the catalogue SOURCE (a loader change must not mask it). The second runs
# EVERY scenario, as the audit does, over seats holding these licences. The third pins the bundler
# check's two legs. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

Describe 'Catalogue rows checked against Microsoft Learn on 2026-10-03 -- what the catalogue says' {
    BeforeAll {
        $root = Split-Path $PSScriptRoot -Parent
        $doc = (Get-Content -LiteralPath (Join-Path $root 'data\M365SkuData.json') -Raw) | ConvertFrom-Json
        $script:clrSi = @{}
        foreach ($p in $doc.suiteIncludes.PSObject.Properties) { $script:clrSi[$p.Name] = @($p.Value) }
        $script:clrAlias = @{}
        foreach ($p in $doc.planCapabilityAliases.PSObject.Properties) { $script:clrAlias[$p.Name] = [string]$p.Value }
        $script:clrQuota = @{}
        foreach ($p in $doc.mailboxQuotaOverrideGB.PSObject.Properties) { $script:clrQuota[$p.Name] = $p.Value }
        $script:clrCaps = @{}
        foreach ($p in $doc.planCapabilities.PSObject.Properties) { $script:clrCaps[$p.Name] = $p.Value }
        $script:clrNames = @{}
        foreach ($p in $doc.skuFriendlyNames.PSObject.Properties) { $script:clrNames[$p.Name] = [string]$p.Value }
        $script:clrPrices = @{}
        foreach ($r in (Import-Csv -LiteralPath (Join-Path $root 'data\M365SkuPricing.csv'))) { $script:clrPrices[$r.SkuPartNumber] = $r.MonthlyPriceEUR }
        $script:clrDonation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        $script:clrRooms = @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'MEETING_ROOM')
    }

    It 'NON-VACUITY: the parse really read the catalogue' {
        $script:clrSi.Keys.Count | Should -BeGreaterThan 50 -Because 'a trimmed or failed parse must not read as "nothing to check"'
        @($script:clrSi['SPB']).Count | Should -BeGreaterThan 10
        $script:clrAlias['Microsoft_365_Business_Premium_(no_Teams)'] | Should -Be 'SPB'
        $script:clrPrices.Count | Should -BeGreaterThan 100
    }

    It 'Teams Rooms Pro, Premium and Standard carry no Exchange plan' {
        foreach ($room in $script:clrRooms) {
            $script:clrSi.ContainsKey($room) | Should -BeTrue -Because "non-vacuity: $room must have a row for its silence to mean anything"
            @($script:clrSi[$room] | Where-Object { $_ -like 'EXCHANGE*' }) | Should -BeNullOrEmpty -Because "Microsoft lists no Exchange plan in $room"
        }
    }

    It 'and they keep the plans Microsoft lists that the audit reads (an over-deletion fails here)' {
        foreach ($room in @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM')) {
            foreach ($tok in @('MCOEV', 'MCOMEETADV', 'INTUNE_A', 'AAD_PREMIUM')) {
                $script:clrSi[$room] | Should -Contain $tok -Because "Learn lists the plan behind $tok in $room"
            }
        }
        foreach ($tok in @('MCOSTANDARD', 'MCOEV', 'MCOMEETADV', 'INTUNE_A')) {
            $script:clrSi['MEETING_ROOM'] | Should -Contain $tok -Because "Learn lists the plan behind $tok in Teams Rooms Standard"
        }
    }

    It 'Business Premium Donation carries exactly Business Premium''s row' {
        # Learn lists every one of Business Premium's 55 service plans in the donation, with the
        # same plan IDs, plus Graph Connectors Search with Index and Immersive spaces for Teams,
        # which no catalogue token represents -- so the row is Business Premium's, token for
        # token, and drifts with it: a token added to one and not the other fails here.
        $script:clrSi.ContainsKey($script:clrDonation) | Should -BeTrue
        (@($script:clrSi[$script:clrDonation]) | Sort-Object) -join ',' |
            Should -Be ((@($script:clrSi['SPB']) | Sort-Object) -join ',')
    }

    It 'Business Premium Donation has no alias to Business Premium and no 100 GB mailbox override (owner decision 2026-10-03)' {
        # The donation has no price. An alias would hand it Business Premium's capability profile
        # AND every family read (the downgrade and arbitrage checks, the 300-seat cap), which treat
        # a Business Premium seat as paid -- measured: 988 more Apps-activation cards and four
        # zero-figure Tier-1 cards on 3,432 swept seats. And no Microsoft page states the Business
        # family's 100 GB mailbox for this licence. A price, an alias or an override arriving later
        # reopens the decision, which is why the price is pinned here too.
        $script:clrAlias.ContainsKey($script:clrDonation) | Should -BeFalse -Because 'owner decision 2026-10-03: no alias while the donation is unpriced'
        $script:clrCaps.ContainsKey($script:clrDonation) | Should -BeFalse -Because 'and no capability profile of its own either'
        $script:clrQuota.ContainsKey($script:clrDonation) | Should -BeFalse -Because 'no Microsoft page confirms a 100 GB mailbox for this licence'
        $script:clrPrices.ContainsKey($script:clrDonation) | Should -BeFalse -Because 'the no-alias decision rests on the licence having no price'
        $script:clrQuota['SPB'] | Should -Be 100 -Because 'non-vacuity: the override this licence does NOT get is real on Business Premium'
    }

    It 'Security and Compliance for Firstline Workers carries Entra ID P2, Defender for Identity and Defender for Cloud Apps' {
        $flw = @($script:clrSi['M365_SECURITY_COMPLIANCE_FOR_FLW'])
        foreach ($tok in @('AAD_PREMIUM_P2', 'ATA', 'ADALLOM_S_STANDALONE')) {
            $flw | Should -Contain $tok -Because "Learn lists $tok in Microsoft 365 Security and Compliance for Firstline Workers"
            $script:clrSi['SPE_F5_SECCOMP'] | Should -Contain $tok -Because 'and its F5 Security + Compliance sibling, which Learn lists with the same security plans, already carries it'
        }
        foreach ($tok in @('ATP_ENTERPRISE', 'THREAT_INTELLIGENCE', 'WIN_DEF_ATP')) {
            $flw | Should -Contain $tok -Because 'the tokens the row already carried stay'
        }
        # 2026-10-13: the Purview Suite's part number is gone from this row. Learn's plan list for the
        # add-on lacks Data Investigations, Information Governance, Insider Risk Management and Records
        # Management of the Purview Suite's (String ID INFORMATION_PROTECTION_COMPLIANCE), so it does
        # not include that product; with the token, 070 booked the 10.40 suite as included in the
        # add-on (tests/PurviewSuiteCoverage.Tests.ps1).
        $flw | Should -Not -Contain 'INFORMATION_PROTECTION_COMPLIANCE' -Because 'the add-on does not include the sellable Purview Suite'
        $script:clrCaps.ContainsKey('M365_SECURITY_COMPLIANCE_FOR_FLW') | Should -BeFalse -Because 'non-vacuity: the add-on has no capability profile, so its row is the only statement'
    }

    It 'Purview Suite for Business carries no archive: Microsoft publishes no plan list for it' {
        $script:clrSi.ContainsKey('M365_PURVIEW_SUITE_BUSINESS') | Should -BeTrue -Because 'non-vacuity: the Business suite has a row'
        $script:clrSi['M365_PURVIEW_SUITE_BUSINESS'] | Should -Not -Contain 'EXCHANGE_ARCHIVE' -Because 'a rights list is not a plan list: add the token only once Microsoft publishes the plans'
    }
    It 'Purview Suite FLW is Microsoft 365 F5 Compliance renamed (2026-10-14): its row is F5 Compliance''s, archive included, and its part number carries no price' {
        # Microsoft's Modern Work Plan Comparison (publish date 1 October 2026) and the Purview service
        # description carry only the new name; F5 Compliance's own Learn plan list has EXCHANGE_S_ARCHIVE_ADDON.
        @($script:clrSi['PURVIEW_SUITE_FLW'] | Sort-Object) | Should -Be @($script:clrSi['SPE_F5_COMP'] | Sort-Object) -Because 'one product, one row'
        $script:clrSi['PURVIEW_SUITE_FLW'] | Should -Contain 'EXCHANGE_ARCHIVE'
        $script:clrNames['PURVIEW_SUITE_FLW'] | Should -Be 'Microsoft Purview Suite FLW' -Because 'the Purview service description''s name for it'
        $script:clrNames['SPE_F5_COMP'] | Should -Be 'Microsoft 365 F5 Compliance Add-on' -Because 'Learn''s licensing reference still carries the old name on the String ID, and names follow that page'
        $script:clrPrices.ContainsKey('PURVIEW_SUITE_FLW') | Should -BeFalse -Because 'the part number is on no Microsoft page; the 6.00 row had no source'
        $script:clrPrices.ContainsKey('SPE_F5_COMP') | Should -BeTrue -Because 'non-vacuity: the prices map is read'
    }
}

Describe 'Catalogue rows checked against Microsoft Learn on 2026-10-03 -- what the audit does with them' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:clbSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:clbScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
        $script:clbDonation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        # The seat-sweep grid's base seat and the traits these cases use (tools/SeatSweep.Grid.psd1).
        $script:clbBase = @{
            UPN = 'learn-rows@contoso.com'; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
            LastSignIn = '2025-03-01'; DaysSinceSignIn = 10; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
            MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
            HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = ''
        }
        $script:clbTraits = @{
            active = @{ TeamsTotal = 80; TeamsChatMsg = 40; EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500
                        ODTotal = 50; SPTotal = 50; HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true; TeamsUsesDesktop = $true }
            room   = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = '' }
            guest  = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true }
            ca     = @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true }
            mdo    = @{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
        }
        # One seat as the sweep worker builds it: EffectiveSkuSet expanded from each held spelling's
        # own row, Capabilities from the held profiles, then every scenario and the row builder.
        function script:Invoke-ClbSeat {
            param([string[]]$Skus, [string[]]$Traits = @('active'))
            $ctx = [UserContext]::new()
            foreach ($k in $script:clbBase.Keys) { $ctx.$k = $script:clbBase[$k] }
            foreach ($t in $Traits) { $bag = $script:clbTraits[$t]; foreach ($k in $bag.Keys) { $ctx.$k = $bag[$k] } }
            $ctx.SkuList = [string[]]$Skus
            $monthly = [decimal]0
            foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
            $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($s in $Skus) {
                [void]$ctx.EffectiveSkuSet.Add($s)
                if ($script:clbSkuData.SuiteIncludes.ContainsKey($s)) { foreach ($inc in $script:clbSkuData.SuiteIncludes[$s]) { [void]$ctx.EffectiveSkuSet.Add($inc) } }
            }
            $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = @{
                SkuData = $script:clbSkuData; TenantFamily = 'Enterprise'
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{}; ExoConnected = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true
                BusinessFamilyConsumed = 0; Lookups = @{ Activations = @{} }
            }
            $recs = @(Invoke-Scenarios -Scenarios $script:clbScenarios -Context $ctx -TenantContext $tenant)
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            return @{ Recs = $recs; Row = $row; Ctx = $ctx }
        }
        # The booked cards that name $Sku in their claim stamp.
        function script:Get-ClbClaims {
            param($Seat, [string]$Sku, [string[]]$Tags = @())
            return @($Seat.Recs | Where-Object {
                $_.Savings -gt 0 -and $_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and
                (@($_.Metadata.FlaggedSkus) -contains $Sku) -and ($Tags.Count -eq 0 -or $_.Tag -in $Tags) })
        }
        function script:Get-ClbAnnual([string]$Sku) { return [math]::Round((Get-SkuMonthlyPrice $Sku) * 12, 2) }
    }

    Context 'Teams Rooms Pro, Premium and Standard' {
        It 'CONTROL: beside Business Premium, 070 calls the same standalone plans redundant (the mechanism fires)' {
            foreach ($plan in @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')) {
                $seat = Invoke-ClbSeat -Skus @('SPB', $plan)
                $dup = @(Get-ClbClaims -Seat $seat -Sku $plan -Tags @('DUPLICATE', 'DUPLICATE_REVIEW'))
                $dup.Count | Should -Be 1 -Because "Business Premium carries $plan's plan"
                $dup[0].Savings | Should -Be (Get-ClbAnnual $plan)
            }
        }

        It '070 calls no Exchange plan redundant beside a Teams Rooms licence -- the licence carries none' {
            # MUTANT: put EXCHANGESTANDARD / EXCHANGEENTERPRISE / EXCHANGE_ARCHIVE back in a Teams
            # Rooms row and its pair below books a duplicate again (42.00 / 82.80 / 31.20).
            foreach ($pair in @(
                @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'),
                @('Microsoft_Teams_Rooms_Pro', 'EXCHANGEENTERPRISE'),
                @('Microsoft_Teams_Rooms_Pro', 'EXCHANGEARCHIVE_ADDON'),
                @('MTR_PREM', 'EXCHANGESTANDARD'),
                @('MTR_PREM', 'EXCHANGEENTERPRISE'),
                @('MTR_PREM', 'EXCHANGEARCHIVE_ADDON'),
                @('MEETING_ROOM', 'EXCHANGESTANDARD')
            )) {
                $seat = Invoke-ClbSeat -Skus $pair
                @(Get-ClbClaims -Seat $seat -Sku $pair[1] -Tags @('DUPLICATE', 'DUPLICATE_REVIEW')) |
                    Should -BeNullOrEmpty -Because "$($pair[0]) carries no Exchange plan, so $($pair[1]) beside it is not redundant"
                @($seat.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) | Should -BeNullOrEmpty
            }
        }

        It 'on a room, the room card assesses that plan instead: one card, the same figure' {
            $seat = Invoke-ClbSeat -Skus @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD') -Traits @('room')
            @($seat.Recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) | Should -BeNullOrEmpty
            $room = @(Get-ClbClaims -Seat $seat -Sku 'EXCHANGESTANDARD' -Tags @('ROOM_EQUIPMENT'))
            $room.Count | Should -Be 1 -Because 'a room mailbox under 50 GB needs no Exchange licence of its own'
            $room[0].Savings | Should -Be ([decimal]42.00)
            $seat.Row.'Savings Breakdown' | Should -Be 'ROOM_EQUIPMENT=42.00'
        }
    }

    Context 'Microsoft 365 Business Premium Donation' {
        It '070 calls a standalone plan Business Premium carries redundant beside the donation' {
            # MUTANT: remove the donation's row (or the token) and each of these stands as an
            # unknown bundle again -- no duplicate is booked.
            foreach ($case in @(
                @{ Plan = 'EXCHANGESTANDARD';      Annual = [decimal]42.00 },
                @{ Plan = 'EXCHANGEARCHIVE_ADDON'; Annual = 31.2d },
                @{ Plan = 'AAD_PREMIUM';           Annual = 76.92d },
                @{ Plan = 'ATP_ENTERPRISE';        Annual = 20.76d }
            )) {
                $seat = Invoke-ClbSeat -Skus @($script:clbDonation, $case.Plan)
                $dup = @(Get-ClbClaims -Seat $seat -Sku $case.Plan -Tags @('DUPLICATE'))
                $dup.Count | Should -Be 1 -Because "the donation carries $($case.Plan)'s plan"
                $dup[0].Savings | Should -Be (Get-ClbAnnual $case.Plan)
                $dup[0].Savings | Should -Be $case.Annual
                $dup[0].Confidence | Should -Be 'High'
            }
        }

        It 'no Entra ID P1 or Defender compliance cost is booked against the plans the donation carries' {
            # MUTANT: drop AAD_PREMIUM and ATP_ENTERPRISE from the donation's row and the combined
            # Conditional Access + Defender compliance card returns at 97.68.
            $seat = Invoke-ClbSeat -Skus @($script:clbDonation) -Traits @('active', 'ca', 'mdo')
            @($seat.Recs | Where-Object { $_.Tag -in @('CA_COMPLIANCE', 'MDO_COMPLIANCE', 'CA_MDO_COMBINED') }) | Should -BeNullOrEmpty
            [decimal](@($seat.Recs | Measure-Object -Property ComplianceCost -Sum).Sum) | Should -Be 0
        }

        It 'CONTROL: the same seat on a licence without those plans books the compliance cost (the mechanism fires)' {
            $seat = Invoke-ClbSeat -Skus @('EXCHANGESTANDARD') -Traits @('active', 'ca', 'mdo')
            $card = @($seat.Recs | Where-Object { $_.Tag -eq 'CA_MDO_COMBINED' })
            $card.Count | Should -Be 1
            $card[0].ComplianceCost | Should -Be ((Get-ClbAnnual 'AAD_PREMIUM') + (Get-ClbAnnual 'ATP_ENTERPRISE'))
        }
    }

    Context 'Microsoft 365 Security and Compliance for Firstline Workers' {
        It '070 calls a standalone Entra ID P2, Defender for Identity and Defender for Cloud Apps redundant beside it' {
            # MUTANT: drop AAD_PREMIUM_P2 / ATA / ADALLOM_S_STANDALONE from the add-on's row and
            # the matching standalone is no longer called redundant.
            foreach ($case in @(
                @{ Skus = @('M365_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'AAD_PREMIUM_P2'); Plan = 'AAD_PREMIUM_P2';     Annual = 109.68d },
                @{ Skus = @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'ATA');             Plan = 'ATA';                Annual = 57.6d },
                @{ Skus = @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'ADALLOM_STANDALONE'); Plan = 'ADALLOM_STANDALONE'; Annual = [decimal]36.00 }
            )) {
                $seat = Invoke-ClbSeat -Skus $case.Skus
                $dup = @(Get-ClbClaims -Seat $seat -Sku $case.Plan -Tags @('DUPLICATE'))
                $dup.Count | Should -Be 1 -Because "the add-on carries $($case.Plan)'s plan"
                $dup[0].Savings | Should -Be (Get-ClbAnnual $case.Plan)
                $dup[0].Savings | Should -Be $case.Annual
            }
        }

        It 'the standalone Entra ID P2 gets ONE treatment: 200 stands down beside the add-on, so the row carries the removal alone' {
            # Before the bundler check read the add-on's row, 070 removed the P2 (109.68) while 200
            # downgraded the same P2 (32.76), and the row summed both: 142.44 against a 109.68
            # licence. MUTANT: drop the row leg from Test-SkuBundlesEntraP2 and 200 books again.
            $seat = Invoke-ClbSeat -Skus @('M365_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'AAD_PREMIUM_P2')
            @(Get-ClbClaims -Seat $seat -Sku 'AAD_PREMIUM_P2').Count | Should -Be 1 -Because 'one licence, one treatment'
            @($seat.Recs | Where-Object { $_.Tag -in @('ENTRA_P2_DOWNGRADE', 'DEFENDER_OVERLAP') }) | Should -BeNullOrEmpty
            $seat.Row.'Savings Breakdown' | Should -Be 'DUPLICATE=109.68'
        }

        It '125 reads the add-on as an Entra ID P1 supplier: handing it back from a guest in Conditional Access scope prices the replacement' {
            # The guest holds Microsoft 365 F1 (which 090 swaps for 5.52) and the add-on. The add-on
            # carries Entra ID P2, so the card's whole route replaces the stack with Entra ID P1:
            # 212.76 - 76.92 = 135.84, less the 5.52 already put forward = 130.32. Before, the add-on
            # read as supplying nothing and the card booked handing it back with no replacement
            # (180.00). KNOWN CONSERVATISM, documented in 125: the residual route still prices the
            # P1 leg although the kept F1 also carries P1 (no survivor test), so the figure is the
            # lower one. MUTANT: drop AAD_PREMIUM_P2 from the add-on's row and this books 180.00.
            $seat = Invoke-ClbSeat -Skus @('M365_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW') -Traits @('guest', 'ca')
            $seat.Ctx.AnnualCost | Should -Be (212.76d)
            $guest = @($seat.Recs | Where-Object { $_.Tag -eq 'GUEST_REVIEW' })
            $guest.Count | Should -Be 1
            $prior = @(Get-ClbClaims -Seat $seat -Sku 'M365_F1' -Tags @('TEAMS_UNBUNDLING'))
            $prior.Count | Should -Be 1 -Because 'non-vacuity: the netted route needs the earlier claim'
            $guest[0].Savings | Should -Be ([math]::Round($seat.Ctx.AnnualCost - (Get-ClbAnnual 'AAD_PREMIUM') - $prior[0].Savings, 2))
            $guest[0].Savings | Should -Be (130.32d)
            $guest[0].Text | Should -Match 'replacing it with Entra ID P1'
        }
    }

    Context 'Microsoft Purview Suite FLW' {
        It 'a standalone archiving add-on beside it is put forward as included in it (2026-10-14: the FLW suite is F5 Compliance renamed and carries its archive)' {
            # Until 2026-10-14 the row carried no archive and the add-on was not put forward: no plan list
            # existed for the FLW part number. F5 Compliance's plan list is its plan list now.
            $seat = Invoke-ClbSeat -Skus @('PURVIEW_SUITE_FLW', 'EXCHANGEARCHIVE_ADDON')
            $dup = @(Get-ClbClaims -Seat $seat -Sku 'EXCHANGEARCHIVE_ADDON' -Tags @('DUPLICATE', 'DUPLICATE_REVIEW'))
            $dup.Count | Should -Be 1
            $dup[0].Savings | Should -Be (Get-ClbAnnual 'EXCHANGEARCHIVE_ADDON')
            $dup[0].Text | Should -Match 'included in Microsoft Purview Suite FLW'
            $f5 = @(Get-ClbClaims -Seat (Invoke-ClbSeat -Skus @('SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON')) -Sku 'EXCHANGEARCHIVE_ADDON' -Tags @('DUPLICATE', 'DUPLICATE_REVIEW'))
            $f5.Count | Should -Be 1 -Because 'CONTROL: F5 Compliance beside the add-on reads the same way'
            $f5[0].Savings | Should -Be $dup[0].Savings
        }
    }
}

Describe 'Test-SkuBundlesEntraP2 -- a profile that names an Entra tier answers, otherwise the spelling''s own row (2026-10-03)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:cbpSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'the Firstline Security and Compliance add-on bundles Entra ID P2 by its row -- it has no profile' {
        $null -eq (Get-PlanCapabilities 'M365_SECURITY_COMPLIANCE_FOR_FLW') | Should -BeTrue -Because 'non-vacuity: only the row can answer'
        $script:cbpSkuData.SuiteIncludes['M365_SECURITY_COMPLIANCE_FOR_FLW'] | Should -Contain 'AAD_PREMIUM_P2'
        Test-SkuBundlesEntraP2 'M365_SECURITY_COMPLIANCE_FOR_FLW' | Should -BeTrue
    }

    It 'a profile that names an Entra tier still decides (Microsoft 365 E5 yes, Business Premium no)' {
        (Get-PlanCapabilities 'SPE_E5').EntraIdTier | Should -Be 'P2'
        Test-SkuBundlesEntraP2 'SPE_E5' | Should -BeTrue
        (Get-PlanCapabilities 'SPB').EntraIdTier | Should -Be 'P1'
        Test-SkuBundlesEntraP2 'SPB' | Should -BeFalse
    }

    It 'a determined profile beats the row, and a profile with no Entra tier falls through to the row (synthetic entries)' {
        $tierP1 = 'ZZ_CLR_PROFILED_P1'; $noTier = 'ZZ_CLR_PROFILE_NO_TIER'; $rowOnly = 'ZZ_CLR_ROW_ONLY'; $bare = 'ZZ_CLR_ROW_WITHOUT_P2'
        try {
            $script:cbpSkuData.PlanCapabilities[$tierP1] = @{ EntraIdTier = 'P1' }
            $script:cbpSkuData.SuiteIncludes[$tierP1]    = @('AAD_PREMIUM_P2')
            $script:cbpSkuData.PlanCapabilities[$noTier] = @{ Tier = 'Add-on' }
            $script:cbpSkuData.SuiteIncludes[$noTier]    = @('AAD_PREMIUM_P2')
            $script:cbpSkuData.SuiteIncludes[$rowOnly]   = @('AAD_PREMIUM_P2')
            $script:cbpSkuData.SuiteIncludes[$bare]      = @('AAD_PREMIUM', 'ATP_ENTERPRISE')
            Test-SkuBundlesEntraP2 $tierP1  | Should -BeFalse -Because 'a profile that names P1 is the determined answer'
            Test-SkuBundlesEntraP2 $noTier  | Should -BeTrue  -Because 'a profile with no Entra tier says nothing about Entra'
            Test-SkuBundlesEntraP2 $rowOnly | Should -BeTrue  -Because 'with no profile the row is the statement'
            Test-SkuBundlesEntraP2 $bare    | Should -BeFalse -Because 'a row without Entra ID P2 bundles none'
        } finally {
            foreach ($k in $tierP1, $noTier, $rowOnly, $bare) {
                $script:cbpSkuData.PlanCapabilities.Remove($k)
                $script:cbpSkuData.SuiteIncludes.Remove($k)
            }
        }
    }

    It 'the prerequisite products stay non-bundlers although Entra Suite''s row carries Entra ID P2' {
        $script:cbpSkuData.SuiteIncludes['ENTRA_SUITE'] | Should -Contain 'AAD_PREMIUM_P2' -Because 'non-vacuity: the row leg would say yes'
        Test-SkuBundlesEntraP2 'ENTRA_SUITE' | Should -BeFalse
        Test-SkuBundlesEntraP2 'AAD_PREMIUM_P2' | Should -BeFalse
    }

    It 'a Teams Rooms licence and an unknown spelling bundle no Entra ID P2' {
        Test-SkuBundlesEntraP2 'Microsoft_Teams_Rooms_Pro' | Should -BeFalse
        Test-SkuBundlesEntraP2 'ZZ_NOT_A_REAL_SKU_CLR' | Should -BeFalse
    }
}
