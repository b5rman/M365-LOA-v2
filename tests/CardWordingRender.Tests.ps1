using module ..\modules\Classes.psm1

# The card sentences added by the wording batch (the unpriced-licence clause on 010's hold, unverified-Exchange
# and Defender-scoped cards and on 030's zero-cost leg; the three-state mail-volume and file-count lead-ins on
# 135, 220, 280 and 120) are rendered through the REAL dashboard chain: the scenarios run for real, the row is
# the one Build-UserRow writes, M365-Heatmap.ps1 emits its page from that CSV, and cleanBody / extractAmount /
# styleNotes / formatRecBody / formatRec are lifted out of the EMITTED page and run in node. A source regex over
# the scenario strings cannot see what the splitter, the advisory partition or the chip extractor do to a
# sentence (the PR #107 and #200 classes), which is why this file exists.
#
# What it pins, per card:
#   * every body bullet is a whole sentence (capital start, terminal stop, 40 words at most), and NO bullet
#     opens on a pronoun (a "They ..." / "It ..." sentence cut loose from the sentence that names its subject);
#   * the new sentence stands as ONE bullet of its own, not glued onto a neighbour and not split;
#   * no figure is pulled out of the unpriced-licence clause, and a card that chipped its money sentence before
#     the change still chips the same figure (the money sentence stays last).
# Needs node, like the other rendered-chain tests; without it the cases are skipped.

$script:cwHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:cwSku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
    $script:cwScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:cwEur = [char]0x20AC
    $script:cwDyn = 'DYN365_BUSCENTRAL_TEAM_MEMBER'
    $script:cwDynName = Resolve-SkuFriendlyName $script:cwDyn
    $script:cwUpn = 'testuser@contoso.com'

    function script:New-CwCtx {
        param([string[]]$Skus)
        $ctx = [UserContext]::new()
        $ctx.UPN = $script:cwUpn; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        [decimal]$monthly = 0
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Skus) {
            [void]$ctx.EffectiveSkuSet.Add($sku)
            foreach ($plan in @($script:cwSku.SuiteIncludes[$sku])) { [void]$ctx.EffectiveSkuSet.Add($plan) }
            $monthly += [decimal](Get-SkuMonthlyPrice $sku)
        }
        $ctx.SkuList = [string[]]$Skus
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:cwSku)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 10
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 10
        $ctx.HasExchangeEntitlement = $true
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $ctx.MissingDataSources = [string[]]@()
        return $ctx
    }

    function script:New-CwTenant {
        param([switch]$ExoUnverified)
        $t = @{
            SkuData = $script:cwSku
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{ $script:cwUpn = @() }; Lookups = @{ Activations = @{} }
            ExoConnected = (-not $ExoUnverified)
        }
        if (-not $ExoUnverified) { $t.ExoDataPopulated = $true }
        return $t
    }

    # Run ONE scenario file for real and return the row Build-UserRow writes for it.
    function script:New-CwRow {
        param([string]$Name, [string]$ScenarioFile, [UserContext]$Ctx, [hashtable]$Tenant)
        $defs = @($script:cwScenarios | Where-Object { $_._SourceFile -like "*$ScenarioFile" })
        if ($defs.Count -ne 1) { throw "case $Name : expected one scenario matching *$ScenarioFile, found $($defs.Count)" }
        $recs = @(Invoke-Scenarios -Scenarios $defs -Context $Ctx -TenantContext $Tenant)
        if ($recs.Count -eq 0) { throw "case $Name : the scenario produced no assessment" }
        $row = Build-UserRow -Context $Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
        $row.'User Principal Name' = "$Name@contoso.com"
        return $row
    }

    function script:Get-CwJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }

    # Bullets of a rendered card, decoded; the chip text(s) the card carries.
    function script:Get-CwBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-CwChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }

    # The cases. Each is one real scenario file on one real seat.
    $mixed = @('SPE_E3', $script:cwDyn)
    $only = @($script:cwDyn)
    $cases = [ordered]@{}
    # -- 010: the three cards that returned before the unpriced clause was built --
    foreach ($shape in @(@{ K = 'mixed'; Skus = $mixed }, @{ K = 'only'; Skus = $only })) {
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000
        $cases["hold-$($shape.K)"] = New-CwRow "hold-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant)
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 2000
        $cases["review-$($shape.K)"] = New-CwRow "review-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant -ExoUnverified)
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.IsSharedMailbox = $true; $c.MailboxType = 'SharedMailbox'; $c.MailboxSizeMB = 1000
        $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Standard Preset'; $c.ODStorageMB = 5000
        $cases["defender-$($shape.K)"] = New-CwRow "defender-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant)
    }
    # -- 030: the zero-cost flat leg, on licences with no list price and on a recognised-free licence --
    foreach ($shape in @(@{ K = 'unpriced'; Skus = $only }, @{ K = 'free'; Skus = @('TEAMS_EXPLORATORY') })) {
        $c = New-CwCtx $shape.Skus; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
        $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'
        $cases["never-$($shape.K)"] = New-CwRow "never-$($shape.K)" '030-NeverSignedIn.ps1' $c (New-CwTenant)
    }
    # -- 135: the three states of the mail volume --
    foreach ($shape in @(@{ K = 'positive'; Total = 150; Row = $true }, @{ K = 'zero'; Total = 0; Row = $true }, @{ K = 'norow'; Total = 0; Row = $false })) {
        $c = New-CwCtx @('SPE_E3')
        $c.ForwardingTarget = 'ext@partner.example'; $c.ForwardingIsExternal = $true; $c.DeliverAndForward = $false
        $c.EmailIntensity = 'Low'; $c.EmailTotal = $shape.Total; $c.EmailReceive = $shape.Total
        if ($shape.Row) { $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn } } else { $c.MissingDataSources = [string[]]@('EmailActivity') }
        $cases["fwd-$($shape.K)"] = New-CwRow "fwd-$($shape.K)" '135-ForwardingMailbox.ps1' $c (New-CwTenant)
    }
    # -- 220: the three states of the SharePoint file count --
    foreach ($shape in @(@{ K = 'positive'; Viewed = 2; Row = $true }, @{ K = 'zero'; Viewed = 0; Row = $true }, @{ K = 'norow'; Viewed = 0; Row = $false })) {
        $c = New-CwCtx @('SPE_E3', 'VISIOONLINE_PLAN1'); $c.SPViewed = $shape.Viewed
        if ($shape.Row) { $c.SharePoint = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn } } else { $c.MissingDataSources = [string[]]@('SharePointActivity') }
        $cases["visio-$($shape.K)"] = New-CwRow "visio-$($shape.K)" '220-VisioSeeded.ps1' $c (New-CwTenant)
    }
    # -- 280: LOW_EXCHANGE and LOW_TEAMS, positive and measured zero --
    foreach ($shape in @(@{ K = 'positive'; Sent = 3; Received = 4; Teams = 7 }, @{ K = 'zero'; Sent = 0; Received = 0; Teams = 0 })) {
        $c = New-CwCtx @('EXCHANGESTANDARD'); $c.HasTeamsEntitlement = $true
        $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.Teams = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $c.EmailIntensity = 'Low'; $c.TeamsIntensity = 'Low'
        $c.EmailSend = $shape.Sent; $c.EmailReceive = $shape.Received; $c.EmailTotal = $shape.Sent + $shape.Received; $c.TeamsTotal = $shape.Teams
        $c.HasAnyActivity = $true; $c.UsesDesktop = $true
        $cases["obs-$($shape.K)"] = New-CwRow "obs-$($shape.K)" '280-UsageObservations.ps1' $c (New-CwTenant)
    }
    # -- 120: the email note, positive and measured zero --
    foreach ($shape in @(@{ K = 'positive'; Total = 30 }, @{ K = 'zero'; Total = 0 })) {
        $c = New-CwCtx @('EXCHANGEENTERPRISE'); $c.MailboxSizeMB = 3000
        $c.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $c.EmailIntensity = 'Low'; $c.EmailTotal = $shape.Total; $c.EmailSend = $shape.Total; $c.HasAnyActivity = $true
        $cases["exo-$($shape.K)"] = New-CwRow "exo-$($shape.K)" '120-ExoRightSizing.ps1' $c (New-CwTenant)
    }

    # Synthetic texts that prove the checks below can FAIL (the vacuous-guard class), carried through the
    # same node run as rows of their own.
    $synthetic = [ordered]@{
        'syn-pronoun'    = 'No list price is on file for Contoso Suite. It is not counted in this figure.'
        'syn-trailing'   = "The licence is held. Potential annual savings: $($script:cwEur)10.00. No list price is on file for Contoso Suite, so it is not counted in this figure."
        'syn-leading'    = "The licence is held. No list price is on file for Contoso Suite, so it is not counted in this figure. Potential annual savings: $($script:cwEur)10.00."
    }

    $script:cwRows = $cases
    $script:cwCards = @{}
    $script:cwTexts = @{}
    # Top-level variables are discovery-phase only in Pester 5, so the run phase asks again.
    if ([bool](Get-Command node -ErrorAction SilentlyContinue)) {
        $folder = Join-Path $TestDrive 'card-wording-render'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $rows = @($cases.Values)
        $rows | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $cases.Keys) {
            $row = $cases[$name]
            $script:cwTexts[$name] = [string]$row.Assessment
            $jobs.Add([ordered]@{ name = $name; text = [string]$row.Assessment; tags = @($row.'All Tags' -split ';\s*' | Where-Object { $_ }); category = [string]$row.'Assessment Category' })
        }
        foreach ($name in $synthetic.Keys) {
            $script:cwTexts[$name] = $synthetic[$name]
            $jobs.Add([ordered]@{ name = $name; text = $synthetic[$name]; tags = @('DISABLED_ACCOUNT'); category = 'Disabled Account' })
        }
        $inputPath = Join-Path $folder 'cases.json'
        $outputPath = Join-Path $folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-CwJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-CwJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-CwJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-CwJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-CwJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-CwJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-CwJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-CwJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-CwJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($card in $rendered.PSObject.Properties) { $script:cwCards[$card.Name] = [string]$card.Value }
    }

    # $KnownPronounLed names a bullet the card ALREADY rendered before this batch (not one of its
    # sentences): 010's qualifying hold arm says "That is achieved by deleting the user account ...".
    function script:Assert-CwWholeBullets {
        param([string]$Name, [string[]]$KnownPronounLed = @())
        $bullets = Get-CwBullets $script:cwCards[$Name]
        $bullets.Count | Should -BeGreaterThan 1 -Because "$Name : the card renders as a bullet list"
        foreach ($b in $bullets) {
            $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Name : a bullet opens on a capital: $b"
            $b | Should -Match '[.!?]$' -Because "$Name : a bullet is a whole sentence: $b"
            if ($KnownPronounLed -notcontains $b) {
                $b | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Name : a pronoun subject must not become its own bullet: $b"
            }
            @($b -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Name : rendered bullet over 40 words: $b"
        }
    }
}

Describe 'The wording batch through the real dashboard chain (node, the emitted page)' {
    It 'the harness runs: every case rendered a card, and the checks can FAIL (a pronoun-led bullet is caught, and a clause after a money sentence kills the chip)' -Skip:(-not $script:cwHasNode) {
        foreach ($name in $script:cwRows.Keys) { $script:cwCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        # non-vacuity of the pronoun check
        $bullets = Get-CwBullets $script:cwCards['syn-pronoun']
        @($bullets | Where-Object { $_ -match '^(It|Its|They|Their|This|That|These|Those)\b' }).Count | Should -Be 1 -Because 'the checker must be able to see a pronoun-led bullet'
        { Assert-CwWholeBullets 'syn-pronoun' } | Should -Throw
        # non-vacuity of the chip checks: a trailing money sentence chips, and a sentence after it takes the chip away
        (Get-CwChips $script:cwCards['syn-leading']) | Should -Be @("Potential annual savings: $($script:cwEur)10.00")
        @(Get-CwChips $script:cwCards['syn-trailing']).Count | Should -Be 0 -Because 'extractAmount anchors on the END of the body, so a clause after the money sentence unbadges it'
    }

    Context '010 -- the hold, unverified-Exchange and Defender-scoped cards' {
        It '<Case> renders whole bullets, the clause stands as one bullet of its own, and no figure is pulled out of it' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'hold-mixed';      Mixed = $true }
            @{ Case = 'hold-only';       Mixed = $false }
            @{ Case = 'review-mixed';    Mixed = $true }
            @{ Case = 'review-only';     Mixed = $false }
            @{ Case = 'defender-mixed';  Mixed = $true }
            @{ Case = 'defender-only';   Mixed = $false }
        ) {
            Assert-CwWholeBullets $Case -KnownPronounLed @('That is achieved by deleting the user account while the hold is active, and it retains all content for eDiscovery at no per-user cost.')
            $clause = (Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced (-not $Mixed)).Trim()
            $clause | Should -BeLike 'No list price is on file for*' -Because 'non-vacuity: the expected clause is the real one'
            $bullets = Get-CwBullets $script:cwCards[$Case]
            @($bullets | Where-Object { $_ -ceq $clause }).Count | Should -Be 1 -Because "$Case : the clause is exactly one whole bullet"
            @($bullets | Where-Object { $_ -match 'No list price' }).Count | Should -Be 1 -Because "$Case : and no other bullet carries a piece of it"
            # None of these cards ever carried a chip (their money is conditional prose or lives in the
            # row's figure), so a chip appearing now is a figure lifted out of the new sentence.
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : no figure is pulled out of the clause"
        }

        It 'the IMPORTANT callout of <Case> still renders after the clause' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'hold-mixed' }, @{ Case = 'review-mixed' }, @{ Case = 'defender-mixed' }
        ) {
            $card = $script:cwCards[$Case]
            $clauseAt = $card.IndexOf('No list price is on file', [StringComparison]::Ordinal)
            $importantAt = $card.IndexOf('<strong>Important:</strong>', [StringComparison]::Ordinal)
            $clauseAt | Should -BeGreaterThan 0
            $importantAt | Should -BeGreaterThan $clauseAt -Because "$Case : callouts are pinned after the bullets"
        }
    }

    Context '030 -- the zero-cost flat leg' {
        It 'a seat with a licence that has no list price renders the clause as one whole bullet; a recognised-free seat renders the old sentence' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'never-unpriced'
            Assert-CwWholeBullets 'never-free'
            $clause = (Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced $true).Trim()
            @(Get-CwBullets $script:cwCards['never-unpriced'] | Where-Object { $_ -ceq $clause }).Count | Should -Be 1
            $script:cwCards['never-unpriced'] | Should -Not -Match 'No financial impact'
            @(Get-CwBullets $script:cwCards['never-free'] | Where-Object { $_ -ceq 'No financial impact, cleanup candidate.' }).Count | Should -Be 1 -Because 'cleanBody turns the " -- " into a comma; the sentence is otherwise untouched'
            foreach ($name in @('never-unpriced', 'never-free')) { @(Get-CwChips $script:cwCards[$name]).Count | Should -Be 0 -Because "$name : the leg books nothing, so no chip" }
        }
    }

    Context '135 -- the mail volume' {
        It '<Case> renders whole bullets with the lead-in as one bullet of its own' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'fwd-positive'; Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery) with low exchange activity (150 emails).' }
            @{ Case = 'fwd-zero';     Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery), and no email was sent or received in the report period.' }
            @{ Case = 'fwd-norow';    Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery), and the email activity report holds no row for the mailbox, so its mail volume could not be measured.' }
        ) {
            Assert-CwWholeBullets $Case
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Lead }).Count | Should -Be 1
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
        }
    }

    Context '220 -- the SharePoint file count' {
        It '<Case> renders whole bullets, the lead-in is one bullet, and the money sentence still chips the same figure' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'visio-positive'; Lead = 'Low SharePoint activity (2 files in the last 90 days) suggests the seeded web app may be sufficient.' }
            @{ Case = 'visio-zero';     Lead = 'No SharePoint files were viewed or edited in the last 90 days, which suggests the seeded web app may be sufficient.' }
            @{ Case = 'visio-norow';    Lead = 'The SharePoint activity report holds no row for this account, so its file activity could not be measured.' }
        ) {
            Assert-CwWholeBullets $Case
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Lead }).Count | Should -Be 1
            $annual = [math]::Round((Get-SkuMonthlyPrice 'VISIOONLINE_PLAN1') * 12, 2)
            @(Get-CwChips $script:cwCards[$Case]) | Should -Be @("Annual savings: $($script:cwEur)$($annual.ToString('N2'))")
        }
    }

    Context '280 and 120 -- the measured zero' {
        It 'LOW_EXCHANGE and LOW_TEAMS render their lead-ins whole: <Case>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'obs-positive'; Exchange = 'Low Exchange activity (3 sent, 4 received).'; Teams = 'Low Teams activity (7 actions).' }
            @{ Case = 'obs-zero';     Exchange = 'No email was sent or received in the report period.'; Teams = 'No Teams chats, calls or meetings attended were recorded in the report period.' }
        ) {
            # two assessments in one row: render-wise they are two cards; the lead sentence is a
            # single-sentence-then-advice body, so the lead stands as a bullet of its own
            $card = $script:cwCards[$Case]
            $card | Should -Not -BeNullOrEmpty
            $text = [System.Net.WebUtility]::HtmlDecode($card)
            $text | Should -BeLike "*$Exchange*"
            $text | Should -BeLike "*$Teams*"
            foreach ($b in (Get-CwBullets $card)) {
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
                $b | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b'
            }
            (Get-CwBullets $card).Count | Should -BeGreaterThan 1
            @(Get-CwBullets $card | Where-Object { $_ -ceq $Exchange }).Count | Should -Be 1
            @(Get-CwBullets $card | Where-Object { $_ -ceq $Teams }).Count | Should -Be 1
        }

        It 'the Plan 2 right-size card keeps its bullets whole with the new email note: <Case>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'exo-positive'; Note = '30 emails in the report period (Low intensity)' }
            @{ Case = 'exo-zero';     Note = 'no email sent or received in the report period' }
        ) {
            Assert-CwWholeBullets $Case
            $text = [System.Net.WebUtility]::HtmlDecode($script:cwCards[$Case])
            $text | Should -BeLike "*$Note*"
        }
    }
}
