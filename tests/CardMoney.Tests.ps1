using module ..\modules\Classes.psm1

# Audit finding 05b (Batch 1): a card writes money the same way on every operator culture. Before this, a card was
# written with the operator's separators, so one tenant's run read "EUR 1 265,64" or "EUR 1'265.64", the dashboard chip
# missed the grouped forms, and two held-back cards kept the tail of the figure they had just removed.
# Every fixture is synthetic (contoso.com).

BeforeDiscovery { $script:cmHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue) }

BeforeAll {
    $script:cmRoot = (Resolve-Path "$PSScriptRoot\..").Path
    foreach ($name in 'Helpers', 'GraphCollection', 'UserContext', 'ScenarioEngine', 'OutputWriter') {
        Import-Module (Join-Path $script:cmRoot "modules\$name.psm1") -Force -DisableNameChecking
    }
    $script:cmSkuData = Initialize-SkuData -ScriptRoot $script:cmRoot -WarningAction SilentlyContinue 6> $null
    $script:cmScenarios = @(Import-Scenarios -Path (Join-Path $script:cmRoot 'scenarios'))
    $script:cmEuro = [string][char]0x20AC

    function script:Invoke-CmUnderCulture {
        param([string]$Culture, [scriptblock]$Action)
        $previous = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            $target = if ($Culture) { [System.Globalization.CultureInfo]::GetCultureInfo($Culture) } else { [System.Globalization.CultureInfo]::InvariantCulture }
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $target
            & $Action
        } finally {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $previous
        }
    }

    # The orchestrator's per-user path: Build-UserContext -> scenarios.
    function script:Invoke-CmSeat {
        param([hashtable]$Seat)
        $upn = 'user@contoso.com'
        $enabled = if ($Seat.ContainsKey('Enabled')) { $Seat.Enabled } else { $true }
        $exo = if ($Seat.ContainsKey('Exo')) { $Seat.Exo } else { $true }
        $inv = @{
            LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = $upn; Department = 'IT'; UserType = 'Member'; AccountEnabled = $enabled } }
            UserLicenseMap = @{ $upn = $Seat.Skus }; UserDisabledPlansMap = @{}; LkpSignIn = @{}; SignInDataLoaded = $true
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpMailboxHoldEvidence = @{}; LkpArchiveStatus = @{}; LkpAutoExpandingArchive = @{}
            LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}; LkpMailboxPrimarySmtp = @{}; LkpSmtpToUpn = @{}
        }
        $lookups = @{
            ActiveUser = @{ $upn = [PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}
            EmailApp = @{}; ODUsage = @{}; TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $thresholds = @{ ExchangeLow = 50; ExchangeHigh = 500; TeamsLow = 20; TeamsHigh = 200; OneDriveLow = 10; OneDriveHigh = 100; SharePointLow = 10; SharePointHigh = 100; InactiveSignInDays = 90 }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } -SkuData $script:cmSkuData -Thresholds $thresholds
        if ($Seat.ContainsKey('Set')) { foreach ($key in $Seat.Set.Keys) { $ctx.$key = $Seat.Set[$key] } }
        $tenant = @{ SkuData = $script:cmSkuData; ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }; AvailableData = @('ActivityData', 'SignInData'); UserDisabledPlansMap = @{}; ExoConnected = $exo; ExoDataPopulated = $exo; Lookups = @{}; TenantFamily = @{}; ReportPeriod = 'D90' }
        @(Invoke-Scenarios -Scenarios $script:cmScenarios -Context $ctx -TenantContext $tenant)
    }

    $never = @{ DaysSinceAccountCreated = 400; LastSignIn = ''; DaysSinceSignIn = '' }
    $dormant = @{ DaysSinceAccountCreated = 800; LastSignIn = '2025-01-01'; DaysSinceSignIn = 600; IsDormant = $true }
    $active = @{ DaysSinceAccountCreated = 800; LastSignIn = '2026-11-27'; DaysSinceSignIn = 1; HasAnyActivity = $true }
    # Receive-only user mailbox: the conversion card, which ends in the 'Potential annual savings' sentence.
    $receiveOnly = @{ MailboxType = 'UserMailbox'; IsAdmin = $false; EmailSend = 0; EmailReceive = 500; EmailTotal = 500; EmailRead = 0; MailboxSizeMB = 2000
        Email = [pscustomobject]@{}; Mailbox = [pscustomobject]@{}; HasAnyActivity = $true }
    $join = { param($A, $B) $m = @{}; foreach ($k in $A.Keys) { $m[$k] = $A[$k] }; foreach ($k in $B.Keys) { $m[$k] = $B[$k] }; $m }
    $withPhone = 'SPE_E5; Microsoft_365_Copilot; PROJECTPREMIUM'
    $noPhone = 'SPE_E3; VISIOCLIENT; PROJECTPREMIUM'
    $script:cmSeats = [ordered]@{
        'never-held'       = @{ Skus = $withPhone; Set = (& $join $never $receiveOnly) }
        'never-booked'     = @{ Skus = $noPhone; Set = (& $join $never $receiveOnly) }
        'dormant-held'     = @{ Skus = $withPhone; Set = (& $join $dormant $receiveOnly) }
        'dormant-booked'   = @{ Skus = $noPhone; Set = (& $join $dormant $receiveOnly) }
        'never-idle'       = @{ Skus = $withPhone; Set = $never }
        'disabled'         = @{ Skus = $withPhone; Enabled = $false; Exo = $false }
        'no-activity'      = @{ Skus = $withPhone; Set = @{ DaysSinceAccountCreated = 800; LastSignIn = '2026-11-27'; DaysSinceSignIn = 1; HasAnyActivity = $false } }
        'e3-light'         = @{ Skus = 'SPE_E3; EMSPREMIUM; Microsoft_365_Copilot'; Set = (& $join $active @{ EmailIntensity = 'Low'; Email = [pscustomobject]@{}; Mailbox = [pscustomobject]@{}; MailboxSizeMB = 500; EmailSend = 2; EmailRead = 3; EmailTotal = 5 }) }
        'e5-overlap'       = @{ Skus = 'SPE_E5; MCOEV; MCOMEETADV; POWER_BI_PRO'; Set = $active }
        'business-addons'  = @{ Skus = 'O365_BUSINESS_PREMIUM; AAD_PREMIUM; INTUNE_A; ATP_ENTERPRISE'; Set = $active }
    }
    $script:cmExpected = @{}
    foreach ($seatName in $script:cmSeats.Keys) {
        $script:cmExpected[$seatName] = Invoke-CmUnderCulture -Culture '' -Action { @(Invoke-CmSeat -Seat $script:cmSeats[$seatName] | ForEach-Object { "$($_.Tag)|$($_.Text)" }) }
    }
}

Describe 'Card money does not depend on the operator culture' {
    It 'the fixtures reach real money cards (non-vacuity)' {
        $all = @($script:cmSeats.Keys | ForEach-Object { $script:cmExpected[$_] })
        [regex]::Matches(($all -join "`n"), $script:cmEuro).Count | Should -BeGreaterThan 20
        @($all | ForEach-Object { ($_ -split '\|')[0] } | Sort-Object -Unique).Count | Should -BeGreaterThan 8
        ($all -join "`n") | Should -Match ([regex]::Escape($script:cmEuro + '1,265.64'))
    }

    It 'every card reads the same under <Culture>' -ForEach @(
        @{ Culture = 'en-US' }, @{ Culture = 'en-BE' }, @{ Culture = 'fr-BE' }, @{ Culture = 'nl-BE' },
        @{ Culture = 'de-CH' }, @{ Culture = 'en-IN' }, @{ Culture = 'ar-SA' }
    ) {
        foreach ($seatName in $script:cmSeats.Keys) {
            $actual = Invoke-CmUnderCulture -Culture $Culture -Action { @(Invoke-CmSeat -Seat $script:cmSeats[$seatName] | ForEach-Object { "$($_.Tag)|$($_.Text)" }) }
            @($actual).Count | Should -Be @($script:cmExpected[$seatName]).Count -Because "$seatName fires the same cards"
            for ($i = 0; $i -lt @($actual).Count; $i++) {
                @($actual)[$i] | Should -BeExactly @($script:cmExpected[$seatName])[$i] -Because "$seatName under $Culture"
            }
        }
    }

    It 'the <Seat> conversion card ends in the complete amount under fr-BE' -ForEach @(@{ Seat = 'never-booked' }, @{ Seat = 'dormant-booked' }) {
        $recs = Invoke-CmUnderCulture -Culture 'fr-BE' -Action { Invoke-CmSeat -Seat $script:cmSeats[$Seat] }
        $card = @($recs | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' })
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 1265.64d
        $card[0].Text | Should -Match ([regex]::Escape("Potential annual savings: $($script:cmEuro)1,265.64.") + '$')
    }

    It 'the held-back <Seat> conversion card keeps no piece of the removed amount under fr-BE' -ForEach @(@{ Seat = 'never-held' }, @{ Seat = 'dormant-held' }) {
        $recs = Invoke-CmUnderCulture -Culture 'fr-BE' -Action { Invoke-CmSeat -Seat $script:cmSeats[$Seat] }
        $card = @($recs | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' })
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -Not -Match 'Potential annual savings'
        # Held over the telephone service (finding 32): the card quotes no amount at all.
        $card[0].Text | Should -Not -Match '\d[.,]\d{2}\b(?! GB)'
        $card[0].Text | Should -Match 'Verify the telephone service of this account first\.'
    }
}

Describe 'Every card-text producer formats numbers with an explicit culture' {
    # The closed class: every file whose strings become card text (the scenarios and the two modules that word money for
    # them). A numeric format string passed to ToString() or String.Format without the invariant culture, a numeric -f
    # item, and in a scenario any -f or bare ToString() at all, read the operator's culture.
    BeforeAll {
        $script:cmProducers = @(Get-ChildItem (Join-Path $script:cmRoot 'scenarios') -Filter '*.ps1') +
            @(Get-Item (Join-Path $script:cmRoot 'modules\Helpers.psm1')) + @(Get-Item (Join-Path $script:cmRoot 'modules\TargetLicense.psm1'))
        $numericFormat = '^[''"]([NnFfCcPpEeGgRr]\d*|[0#][0#,.]*)[''"]$'
        $script:cmOffenders = [System.Collections.Generic.List[string]]::new()
        $script:cmInvariantCalls = 0
        foreach ($file in $script:cmProducers) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $isScenario = $file.Directory.Name -eq 'scenarios'
            foreach ($call in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true))) {
                $member = $call.Member.Extent.Text
                # A call without arguments has a null Arguments list, which piped on its own would count as one argument.
                $arguments = @($call.Arguments | Where-Object { $_ } | ForEach-Object { $_.Extent.Text })
                if ($member -eq 'ToString') {
                    if ($arguments.Count -eq 0) {
                        if ($isScenario) { $script:cmOffenders.Add("$($file.Name):$($call.Extent.StartLineNumber) $($call.Extent.Text)") }
                    } elseif ($arguments[0] -match $numericFormat) {
                        if ($arguments.Count -ge 2 -and $arguments[1] -match 'Invariant') { $script:cmInvariantCalls++ }
                        else { $script:cmOffenders.Add("$($file.Name):$($call.Extent.StartLineNumber) $($call.Extent.Text)") }
                    }
                } elseif ($member -eq 'Format' -and $call.Expression.Extent.Text -match '(?i)^\[(system\.)?string\]$') {
                    if ($arguments[0] -notmatch 'Invariant') { $script:cmOffenders.Add("$($file.Name):$($call.Extent.StartLineNumber) $($call.Extent.Text)") }
                }
            }
            foreach ($operation in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and $n.Operator -eq [System.Management.Automation.Language.TokenKind]::Format }, $true))) {
                if ($isScenario -or $operation.Left.Extent.Text -match '\{\d+(,\s*-?\d+)?:[NnFfCcPpEeGgRr0#]') {
                    $script:cmOffenders.Add("$($file.Name):$($operation.Extent.StartLineNumber) $($operation.Extent.Text)")
                }
            }
        }
    }

    It 'no producer formats a number with the operator culture' {
        ($script:cmOffenders -join "`n") | Should -BeNullOrEmpty
    }

    It 'the guard sees the calls it is about (non-vacuity)' {
        $script:cmProducers.Count | Should -BeGreaterThan 70
        $script:cmInvariantCalls | Should -BeGreaterThan 570
    }
}

Describe 'The euro chip takes a complete amount from an earlier run''s card text (real JS, node)' -Skip:(-not $script:cmHasNode) {
    BeforeAll {
        $folder = Join-Path $TestDrive 'chip'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $recs = Invoke-CmSeat -Seat $script:cmSeats['never-booked']
        $upn = 'user@contoso.com'
        $ctx = [UserContext]::new()
        $ctx.UPN = $upn; $ctx.DisplayName = 'Synthetic user'; $ctx.AssignedSkus = 'SPE_E3'; $ctx.SkuList = @('SPE_E3'); $ctx.IsLicensed = $true
        $ctx.AnnualCost = 476.04d; $ctx.MonthlyCost = 39.67d;$ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{ LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{} }
        @($row) | Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & (Join-Path $script:cmRoot 'postprocess\M365-Heatmap.ps1') -OutputFolder $folder *> $null
        $html = Get-Content -LiteralPath (Get-ChildItem $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1).FullName -Raw -Encoding UTF8
        $match = [regex]::Match($html, 'function extractAmount\(body\) \{[\s\S]*?\r?\n\}')
        if (-not $match.Success) { throw 'extractAmount was not found in the rendered page' }
        $script:cmChipJs = $match.Value

        # Texts reach node through a UTF-8 file and answers come back through one.
        function script:Get-CmChips {
            param([string[]]$Texts)
            $script = Join-Path $TestDrive "chip-$([guid]::NewGuid().ToString('N')).js"
            $result = "$script.json"
            $literal = ConvertTo-Json -InputObject @($Texts) -Compress
            $js = $script:cmChipJs + "`nvar texts = $literal;`nrequire('fs').writeFileSync(" + ($result | ConvertTo-Json) + ", JSON.stringify(texts.map(function (t) { return extractAmount(t); })), 'utf8');"
            [System.IO.File]::WriteAllText($script, $js, [System.Text.UTF8Encoding]::new($false))
            $raw = (& node $script 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "node failed (exit $LASTEXITCODE): $raw" }
            @([System.IO.File]::ReadAllText($result, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        }

        # Every separator pair any culture .NET lists writes with N2, one culture standing for each.
        $script:cmPairs = [ordered]@{}
        foreach ($culture in [System.Globalization.CultureInfo]::GetCultures([System.Globalization.CultureTypes]::AllCultures)) {
            if (-not $culture.Name) { continue }
            $key = (1234567.89).ToString('N2', $culture)
            if (-not $script:cmPairs.Contains($key)) { $script:cmPairs[$key] = $culture }
        }
        $e = $script:cmEuro
        $script:cmShapes = @(
            "Potential savings: $($e){m}/mo ($($e){y}/yr)"
            "Annual cost: $($e){y}"
            "Annual compliance cost: $($e){y}/yr"
            "Saves $($e){m}/mo ($($e){y}/yr)"
            "Estimated compliance cost: $($e){y}/yr"
            "Estimated savings: $($e){y}"
            "Potential annual savings: $($e){y}"
        )
    }

    It 'covers every separator pair .NET lists (non-vacuity)' {
        $script:cmPairs.Count | Should -BeGreaterThan 5
        @($script:cmPairs.Keys | Where-Object { $_.Contains([char]0x202F) }).Count | Should -BeGreaterThan 0
        @($script:cmPairs.Keys | Where-Object { $_.Contains([char]0x2019) }).Count | Should -BeGreaterThan 0
        @($script:cmPairs.Keys | Where-Object { $_.Contains([char]0x066B) }).Count | Should -BeGreaterThan 0
    }

    It 'chips the whole sentence for every shape under every separator pair' {
        $texts = [System.Collections.Generic.List[string]]::new()
        $sentences = [System.Collections.Generic.List[string]]::new()
        foreach ($culture in $script:cmPairs.Values) {
            foreach ($amount in 42.5d, 1265.64d, 1234567.89d) {
                foreach ($shape in $script:cmShapes) {
                    $sentence = $shape.Replace('{y}', $amount.ToString('N2', $culture)).Replace('{m}', ([math]::Round($amount / 12, 2)).ToString('N2', $culture))
                    $sentences.Add("$($culture.Name): $sentence")
                    $texts.Add("A fact about the account. $sentence.")
                }
            }
        }
        $chips = Get-CmChips -Texts $texts.ToArray()
        $chips.Count | Should -Be $texts.Count
        $missed = for ($i = 0; $i -lt $texts.Count; $i++) {
            $expected = $sentences[$i].Substring($sentences[$i].IndexOf(': ') + 2)
            if (("$($chips[$i].amount)".TrimEnd('.') -cne $expected) -or $chips[$i].body.Contains($script:cmEuro)) { "$($sentences[$i]) -> '$($chips[$i].amount)'" }
        }
        (@($missed) -join "`n") | Should -BeNullOrEmpty
    }

    It 'chips every shape with the typewriter apostrophe older Windows formats grouped with' {
        # No culture on this runtime lists it; Windows PowerShell wrote de-CH amounts as 1'265.64.
        $sentences = @($script:cmShapes | ForEach-Object { $_.Replace('{y}', "1'265.64").Replace('{m}', "1'005.47") })
        $chips = Get-CmChips -Texts @($sentences | ForEach-Object { "A fact. $_." })
        $chips.Count | Should -Be $sentences.Count
        for ($i = 0; $i -lt $sentences.Count; $i++) { "$($chips[$i].amount)".TrimEnd('.') | Should -BeExactly $sentences[$i] }
    }

    It 'chips no part of an amount that is not the end of the sentence: <Name>' -ForEach @(
        @{ Name = 'words after it'; Text = 'A fact. Potential annual savings: EUR1{g}265,64 once the hold is cleared.' }
        @{ Name = 'a conditional label'; Text = 'A fact. Potential savings if confirmed: EUR1{g}265,64.' }
        @{ Name = 'a separator with no digit after it'; Text = 'A fact. Potential annual savings: EUR1{g}.' }
        @{ Name = 'an ordinary space inside the figure'; Text = 'A fact. Potential annual savings: EUR1 265,64.' }
        @{ Name = 'a separator with no digit after it, before the closing stop'; Text = 'A fact. Annual cost: EUR1{g}.' }
    ) {
        $card = $Text.Replace('EUR', $script:cmEuro).Replace('{g}', [string][char]0x202F)
        $chip = @(Get-CmChips -Texts @($card))[0]
        $chip.amount | Should -BeNullOrEmpty
        $chip.body | Should -BeExactly $card
    }

    It 'chips an invariant card exactly as before: <Card>' -ForEach @(
        @{ Card = 'A fact. Potential annual savings: EUR1,265.64.'; Expected = 'Potential annual savings: EUR1,265.64' }
        @{ Card = 'A fact. Annual cost: EUR476.04.'; Expected = 'Annual cost: EUR476.04.' }
        @{ Card = 'A fact. Savings: EUR3.24/mo (EUR38.88/yr).'; Expected = 'Savings: EUR3.24/mo (EUR38.88/yr)' }
    ) {
        $chip = @(Get-CmChips -Texts @($Card.Replace('EUR', $script:cmEuro)))[0]
        $chip.amount | Should -BeExactly $Expected.Replace('EUR', $script:cmEuro)
    }
}
