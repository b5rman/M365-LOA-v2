# UnassessedLicenceScenarios.Tests.ps1 -- the class rule of 2026-10-12: a scenario never PRICES, NAMES AS PAID or CLAIMS AS PART OF A FIGURE a
# licence that is tenant-level or a Dynamics 365 app (Test-SkuIsAssessable is false for it).
#
# WHY. Build-UserContext keeps two kinds of held part number out of MonthlyCost / AnnualCost (the tenant-level subscriptions, whose price is
# per tenant, and the Dynamics 365 app licences, which the audit collects no usage for), and counts them aside (UnassessedAnnualCost,
# UnassessedSkus, the spend, the pool). Both are PRICED all the same, so Get-SkuMonthlyPrice returns that price to any scenario that sums the
# price of what an account holds on its own -- and the first seat sweep of the cost split (12 seats booking more and 8 booking less than master
# on two stacks) found exactly that: 160 booked a Dynamics licence held by a room, 050 subtracted one from a cost it was never in and took a
# suite's right-size away. Cards that said "free SKU only", "no financial impact" or "other priced licenses ... are also removed" were false
# of an account whose only licence was one of these.
#
# THE SHARED READING (not a patch per scenario): Helpers' Test-SkuIsAssessable is the one question a scenario asks before it prices, names or
# claims a HELD licence; Get-UnassessedLicenceClause is the one sentence a card adds to say such a licence is held, counted in spend, not
# assessed, and not in the card's figure; Get-PaidSkuStack leaves a priced counted-aside licence out of the claim stamp. Every other
# reading of "held and priced" in scenarios/ is either a loop over a NAMED target or source (the scenario picked it by part number) or a loop
# the pin below proves closed.
#
# THE SIGN-IN EXCEPTION (owner decision 2026-10-12, the second one): a whole-account removal that stands on sign-in evidence alone -- 010's
# disabled account (the standard card, the unverified-Exchange card and the hold card), 030's never-signed-in account (both legs of the flat
# removal) and 040's dormant account (the base card of a non-admin and DORMANT_ADMIN), hold-blocked variants included -- is dead on every
# channel, so the Dynamics 365 licence it holds is as removable as its Microsoft 365 licence. Those cards CLAIM it through Helpers'
# Add-UnassessedLicenceClaim: the figure gains the licence's yearly price (an explicit figure, because a Tier-1 Savings of 0 is OutputWriter's
# AnnualCost fallback), the claim stamp names it on top of the whole paid stack, Metadata.ClaimsUnassessedCost carries the amount, and the
# claimed sentence (Get-UnassessedLicenceClause -Claimed) takes the place of the not-assessed one. A card that rests on activity never claims it:
# the automation cards (an automation account may drive Dynamics through its API), the shared-mailbox conversions, STALE_SIGNIN, the admin
# base card and every other scenario stay as they were -- the pins below hold them byte for byte.
#
# WHAT THIS FILE PINS
#   1. The two helpers and Get-PaidSkuStack (unit tests, with the controls that can fail them).
#   2. Every scenario site that read such a price, each with its CONTROL: the same seat without the Dynamics licence books the same figure and
#      reads the same card (the clause apart); an ordinary add-on beside it still changes the card; a Dynamics-ONLY account is not called free.
#   3. A SOURCE PIN: an AST scan of scenarios/ finds every loop or pipeline that passes the element it iterates to Get-SkuMonthlyPrice. Each
#      must carry Test-SkuIsAssessable (in the loop, or in the assignment of the list it iterates), or sit in the allow-list below WITH its
#      reason; the allow-list must match the unguarded sites EXACTLY, so a new unguarded loop fails and so does a stale entry. The reasons
#      are checked against the data (a literal scan of scenarios/, the catalogue sets the closed lists come from, the coverage tokens).
#   4. A BEHAVIOURAL TWIN PIN: the same seats with and without a Dynamics licence, every scenario, no money field (tag, tier, savings,
#      confidence, priority, claim stamp) moves except through the by-design gates listed in the test -- and the claiming routes, which move
#      by EXACTLY the licence's yearly price (the positive half of the pin) and are the only cards that carry the claim marker.
#   5. THE CLAIMING ARMS (the Describe that follows the per-arm table): each of the nine arms against its twin without the licence -- the
#      figure, the stamp, the marker, the claimed sentence once and the not-assessed one never, where it stands -- on a Dynamics-only account
#      too, and on the row Build-UserRow writes; plus the helper's unit tests.
# Every fixture is synthetic (contoso.com); grid seats are built the way tools/SeatSweep.Worker.ps1 builds them. A scenario that stands down
# returns $null, and @(... Evaluate ...) of a null is ONE element: results are counted NON-NULL.
using module ..\modules\Classes.psm1

Set-StrictMode -Version Latest

Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:ulRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:ulSku = Initialize-SkuData -ScriptRoot $script:ulRoot -WarningAction SilentlyContinue 6> $null
    $script:ulGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:ulScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:ulEur = [string][char]0x20AC
    $script:ulDyn = 'DYN365_ENTERPRISE_SALES'            # a Dynamics 365 app licence with a price (91.00 a month)
    $script:ulDynName = Resolve-SkuFriendlyName $script:ulDyn
    $script:ulDynUnpriced = 'DYN365_BUSCENTRAL_PREMIUM'  # named, no price row: the legacy "paid at an unknown price" reading
    $script:ulStorage = 'SHAREPOINTSTORAGE'              # a tenant-level part number with a price

    function script:Copy-UlValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-UlValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-UlValue -Value $_ }) }
        return $Value
    }

    # A seat the way tools/SeatSweep.Worker.ps1 builds it: the grid's Base, a shape's traits in order, then the cost split Build-UserContext
    # applies (a tenant-level part number contributes to no per-user figure; a Dynamics 365 app licence goes to the unassessed cost and the
    # unassessed list), the effective set, the capabilities and the unknown-licence flags.
    function script:New-UlSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string]$Family = 'Enterprise', [switch]$Pstn)
        if (-not $script:ulGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:ulGrid.Base.Keys) { $ctx.$k = $script:ulGrid.Base[$k] }
        foreach ($tn in @($script:ulGrid.Shapes[$Shape])) {
            $bag = $script:ulGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        # '_Tenant' is not a context field: it carries per-seat tenant data (the sweep worker's convention), applied to the tenant below.
        foreach ($k in $Override.Keys) { if ($k -ne '_Tenant') { $ctx.$k = $Override[$k] } }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        $unassessed = [decimal]0
        $held = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            if (Test-SkuIsTenantLevel -Sku $s -SkuData $script:ulSku) { continue }
            if (Test-SkuIsUnassessedApp -Sku $s -SkuData $script:ulSku) { $unassessed += [decimal](Get-SkuMonthlyPrice $s); $held.Add($s); continue }
            $monthly += [decimal](Get-SkuMonthlyPrice $s)
        }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.UnassessedAnnualCost = [math]::Round($unassessed * 12, 2); $ctx.UnassessedSkus = [string[]]@($held)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:ulSku.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.UnknownSkus = @(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:ulSku)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:ulGrid.Tenant.Keys) { $tenant[$k] = Copy-UlValue -Value $script:ulGrid.Tenant[$k] }
        $tenant.SkuData = $script:ulSku; $tenant.TenantFamily = $Family
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        # Microsoft 365 E5 without a call log is held over its Phone System (audit finding 32). These seats test other rules, so that plan is off.
        if ($Skus -contains 'SPE_E5') { $tenant.UserLicenseOffTokensMap = @{ ($ctx.UPN) = @{ 'SPE_E5' = [string[]]@('MCOEV') } } }
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:ulGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-UlValue -Value $script:ulGrid.TenantWithPstn[$k] }
        }
        if ($Override.ContainsKey('_Tenant')) { foreach ($k in $Override['_Tenant'].Keys) { $tenant[$k] = $Override['_Tenant'][$k] } }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }

    function script:Get-UlDefinition {
        param([string]$Tag)
        $found = @($script:ulScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($found.Count -ne 1) { throw "expected one scenario '$Tag', found $($found.Count)" }
        return $found[0]
    }

    # One scenario definition on one seat, no prior results: every NON-NULL result.
    function script:Get-UlRecs {
        param([string]$Def, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Prior = @{}, [switch]$Pstn)
        $definition = Get-UlDefinition -Tag $Def
        $seat = New-UlSeat -Shape $Shape -Skus $Skus -Override $Override -Pstn:$Pstn
        $out = @(& $definition.Evaluate $seat.Ctx $Prior $seat.Tenant | Where-Object { $null -ne $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $definition.Tag } }
        return , $out
    }

    # Scenarios in priority order through the real engine (a prior scenario's results reach the later ones), optional stub claims first.
    function script:Get-UlChain {
        param([string[]]$Defs, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [object[]]$Stubs = @())
        $definitions = @($Stubs) + @($Defs | ForEach-Object { Get-UlDefinition -Tag $_ })
        $seat = New-UlSeat -Shape $Shape -Skus $Skus -Override $Override
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $definitions -Context $seat.Ctx -TenantContext $seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape / $($Skus -join '+')" }
        return , $recs
    }

    # A prior scenario that claims SKUs at a booked saving (the FlaggedSkus convention). Tier 1 = a whole-stack removal at full cost (030, 040,
    # 091), which is what 125's already-claimed arm reads (any prior with Tier 1 and Savings above 0); Tier 2 = a swap or downgrade.
    function script:New-UlClaim {
        param([string]$Tag, [string[]]$Sku, [decimal]$Savings = 100, [int]$Tier = 2)
        @{
            Tag = $Tag; Category = 'Stub'; Tier = $Tier; Confidence = 'Medium'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = $Tag; $r.Text = 'prior stub'; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'
                $r.Metadata.FlaggedSkus = [string[]]@($Sku)
                return $r
            }.GetNewClosure()
        }
    }

    # The ONE card of a tag a seat produces. A card that is absent fails here, loudly: a missing card would make every comparison vacuous.
    function script:Get-UlCard {
        param([string]$Def, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string]$Tag = '', [object[]]$Recs = $null)
        if ($null -eq $Recs) { $Recs = Get-UlRecs -Def $Def -Shape $Shape -Skus $Skus -Override $Override }
        $want = if ($Tag) { $Tag } else { (Get-UlDefinition -Tag $Def).Tag }
        $hit = @($Recs | Where-Object { $_.Tag -eq $want })
        if ($hit.Count -lt 1) { throw "non-vacuity: $Def produced no $want card on $Shape / $($Skus -join '+') (it produced: $((@($Recs | ForEach-Object { $_.Tag }) -join ', ')))" }
        return $hit[0]
    }

    # The clause the helper builds for a seat (the sentence form, or the parenthetical), so a test removes EXACTLY what the card was given.
    # -Reason is the route's own evidence (with -Claimed); -PriorResults is the set the card read (the "already included" form beside a booked claim).
    function script:Get-UlClause {
        param([string[]]$Skus, [switch]$Inline, [switch]$Claimed, [string]$Reason = '', $PriorResults = $null)
        $ctx = (New-UlSeat -Shape 'nonGuestActive' -Skus $Skus).Ctx
        return (Get-UnassessedLicenceClause -Ctx $ctx -Inline:$Inline -Claimed:$Claimed -Reason $Reason -PriorResults $PriorResults)
    }

    # The route's own evidence, as each claiming scenario writes it into the claimed sentence ("included in this figure because <this>"). 030's is
    # RECORD-BASED (the second fix round): its own card calls a missing record ambiguous on an account created before April 2020 or with no creation
    # date, so the claim says only that the account shows no sign-in on record. 040's and 010's say what their own cards show, and a card of either
    # route never says a sign-in is missing from the record (a dormant account has one; a disabled account may have signed in yesterday).
    $script:ulReasonRecord = 'the account shows no sign-in on record'
    $script:ulReasonDormant = 'the account shows no recent interactive sign-in'
    $script:ulReasonDisabled = 'the account is disabled'

    # A prior set holding ONE rec the way an earlier assessment leaves it: Tier 1, a figure and, when -Claim is not $null, the claim marker
    # Add-UnassessedLicenceClaim writes. The default is a BOOKED claim: a Savings above 0 and a marker above 0.
    function script:New-UlPrior {
        param([decimal]$Savings = 1568.04, $Claim = ([decimal]1092.00), [string]$Tag = 'NEVER_SIGNED_IN', [switch]$HoldBlocked)
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Tier = 1; $r.Savings = $Savings; $r.Confidence = 'High'; $r.Priority = 30
        if ($null -ne $Claim) { $r.Metadata['ClaimsUnassessedCost'] = $Claim }
        if ($HoldBlocked) { $r.Metadata['HoldBlocked'] = $true }
        return @{ $Tag = @($r) }
    }
    $script:ulBookedPriors = New-UlPrior

    # --------------------------------------------------------------------------------------------------------------------------------
    # The source scan behind the pin. For every `Get-SkuMonthlyPrice <x>` whose argument is the element the nearest enclosing iteration
    # hands it (a foreach variable, or $_ inside Where-Object / ForEach-Object / Sort-Object / ...), report the site and whether the
    # iteration is guarded: Test-SkuIsAssessable inside the loop body or pipeline command, or in the assignment of the list the loop
    # iterates (followed through up to three variables, each assigned from a guarded one). Reading the price of a NAMED licence is not a
    # site: only the element of a loop over the held (or a derived) list is.
    # --------------------------------------------------------------------------------------------------------------------------------
    function script:Get-UlFirstArgument {
        param($Cmd)
        $els = @($Cmd.CommandElements)
        for ($i = 1; $i -lt $els.Count; $i++) {
            $e = $els[$i]
            if ($e -is [System.Management.Automation.Language.CommandParameterAst]) {
                if ($e.Argument) { return $e.Argument }
                if ($i + 1 -lt $els.Count) { return $els[$i + 1] }
                return $null
            }
            return $e
        }
        return $null
    }
    function script:Get-UlNormal { param([string]$Text) return (($Text -replace '\s+', ' ').Trim()) }
    # A variable is guarded when EVERY assignment to it is: the right-hand side calls Test-SkuIsAssessable, or its pipeline starts from
    # a variable that is itself guarded (followed through up to three hops). One unguarded assignment leaves it unguarded.
    function script:Test-UlVariableGuarded {
        param($Ast, [string]$VarName, [int]$Depth = 0)
        if ($Depth -gt 3) { return $false }
        $assigns = @($Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq $VarName }, $true))
        if ($assigns.Count -eq 0) { return $false }
        foreach ($a in $assigns) {
            $guardCalls = @($a.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Test-SkuIsAssessable' }, $true))
            if ($guardCalls.Count -gt 0) { continue }
            $viaHead = $false
            $pipes = @($a.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.PipelineAst] }, $true))
            foreach ($pipe in $pipes) {
                $first = $pipe.PipelineElements[0]
                $head = $first.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | Select-Object -First 1
                if ($head -and $head.VariablePath.UserPath -ne $VarName -and (Test-UlVariableGuarded -Ast $Ast -VarName $head.VariablePath.UserPath -Depth ($Depth + 1))) { $viaHead = $true; break }
            }
            if (-not $viaHead) { return $false }
        }
        return $true
    }
    function script:Get-UlPriceSites {
        param([string]$Folder)
        $iterCommands = @('Where-Object', 'ForEach-Object', 'Sort-Object', 'Select-Object', 'Group-Object', 'Measure-Object', 'Sort', 'Where', 'ForEach', '%', '?')
        $rows = [System.Collections.Generic.List[object]]::new()
        foreach ($f in (Get-ChildItem -LiteralPath $Folder -Filter '*.ps1' | Sort-Object Name)) {
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
            if (@($errors).Count -gt 0) { throw "$($f.Name) does not parse: $($errors[0].Message)" }
            $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-SkuMonthlyPrice' }, $true))
            foreach ($c in $calls) {
                $arg = Get-UlFirstArgument $c
                $argText = if ($arg) { Get-UlNormal $arg.Extent.Text } else { '' }
                $loop = $null; $pipeCmd = $null; $node = $c.Parent
                while ($null -ne $node) {
                    if ($node -is [System.Management.Automation.Language.ForEachStatementAst]) {
                        if ($c.Extent.StartOffset -ge $node.Body.Extent.StartOffset -and $c.Extent.EndOffset -le $node.Body.Extent.EndOffset) { $loop = $node; break }
                    }
                    if ($node -is [System.Management.Automation.Language.CommandAst] -and $node -ne $c) {
                        $name = $node.GetCommandName()
                        if ($name -and ($name -in $iterCommands)) { $pipeCmd = $node; break }
                    }
                    $node = $node.Parent
                }
                if ($null -eq $loop -and $null -eq $pipeCmd) { continue }
                $loopVar = if ($loop) { '$' + $loop.Variable.VariablePath.UserPath } else { '$_' }
                if (-not (($argText -eq $loopVar) -or ($argText -eq '$_' -and $pipeCmd))) { continue }
                if ($loop) {
                    $source = Get-UlNormal $loop.Condition.Extent.Text
                    $scopeNodes = @($loop.Body, $loop.Condition)
                } else {
                    # a pipeline stage: the source is the HEAD of its pipeline, and an earlier stage that guards covers a later one
                    $source = ''
                    $scopeNodes = @($pipeCmd)
                    $pl = $pipeCmd.Parent
                    if ($pl -is [System.Management.Automation.Language.PipelineAst]) {
                        $els = @($pl.PipelineElements)
                        $idx = [array]::IndexOf($els, $pipeCmd)
                        $source = Get-UlNormal $els[0].Extent.Text
                        $scopeNodes = @($els[0..$idx])
                    }
                }
                $inScope = $false
                foreach ($sn in $scopeNodes) {
                    if (@($sn.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Test-SkuIsAssessable' }, $true)).Count -gt 0) { $inScope = $true; break }
                }
                $bySource = $false
                if (-not $inScope -and $source -match '^\$([A-Za-z_][A-Za-z0-9_]*)$') { $bySource = Test-UlVariableGuarded -Ast $ast -VarName $Matches[1] }
                $rows.Add([pscustomobject]@{ File = $f.Name; Line = $c.Extent.StartLineNumber; Arg = $argText; Source = $source; Guarded = ($inScope -or $bySource) })
            }
        }
        return , $rows.ToArray()
    }
}

Describe 'Test-SkuIsAssessable -- the one question a scenario asks before it prices, names or claims a held licence' {
    It 'is false for a tenant-level part number the catalogue lists, whatever its price' {
        foreach ($sku in @('SHAREPOINTSTORAGE', 'DYN365_CUSTOMER_INSIGHTS_BASE', 'Windows_365_S_2vCPU_4GB_128GB')) {
            (Get-SkuMonthlyPrice $sku) | Should -BeGreaterThan 0 -Because "non-vacuity: $sku is PRICED, which is what makes it a trap"
            Test-SkuIsAssessable -Sku $sku -SkuData $script:ulSku | Should -BeFalse -Because "$sku is tenant-level"
        }
    }
    It 'is false for a Dynamics 365 app licence by NAME, priced or not' {
        (Get-SkuMonthlyPrice $script:ulDyn) | Should -Be 91.00
        Test-SkuIsAssessable -Sku $script:ulDyn -SkuData $script:ulSku | Should -BeFalse
        (Get-SkuMonthlyPrice $script:ulDynUnpriced) | Should -Be 0 -Because 'non-vacuity: this one has no price row'
        Test-SkuIsAssessable -Sku $script:ulDynUnpriced -SkuData $script:ulSku | Should -BeFalse -Because 'the name decides, not the price'
        foreach ($sku in @('D365_MARKETING_USER', 'Dynamics_365_Anything', 'CRMSTORAGE', 'dyn365_lowercase_spelling')) {
            Test-SkuIsAssessable -Sku $sku -SkuData $script:ulSku | Should -BeFalse -Because "$sku matches the Dynamics name pattern"
        }
    }
    It 'is true for a Microsoft 365 licence, a free licence, a Power BI licence, a Teams Rooms licence and a blank spelling' {
        foreach ($sku in @('SPE_E3', 'ENTERPRISEPACK', 'EXCHANGESTANDARD', 'POWER_BI_PRO', 'Microsoft_Teams_Rooms_Pro', 'FLOW_FREE', 'CPC_E_2C_4GB_128GB', 'Microsoft_365_Copilot')) {
            Test-SkuIsAssessable -Sku $sku -SkuData $script:ulSku | Should -BeTrue -Because $sku
        }
        Test-SkuIsAssessable -Sku '' -SkuData $script:ulSku | Should -BeTrue -Because 'there is nothing to exclude, and a blank prices at 0 anyway'
        Test-SkuIsAssessable -Sku $null -SkuData $script:ulSku | Should -BeTrue
    }
    It 'strips a zero-width character before it decides' {
        $zw = [string][char]0x200B
        Test-SkuIsAssessable -Sku ($script:ulDyn + $zw) -SkuData $script:ulSku | Should -BeFalse
        Test-SkuIsAssessable -Sku ($zw + 'SPE_E3') -SkuData $script:ulSku | Should -BeTrue
    }
    It 'a subscription the tenant owns as a whole (AppliesTo Company) is never assessable, whatever the part number' {
        $company = [PSCustomObject]@{ SkuPartNumber = 'SPE_E3'; AppliesTo = 'Company' }
        $user = [PSCustomObject]@{ SkuPartNumber = 'SPE_E3'; AppliesTo = 'User' }
        Test-SkuIsAssessable -Sku 'SPE_E3' -SubscribedSkus @($company) -SkuData $script:ulSku | Should -BeFalse
        Test-SkuIsAssessable -Sku 'SPE_E3' -SubscribedSkus @($user) -SkuData $script:ulSku | Should -BeTrue -Because 'CONTROL: the same part number on a user subscription'
        $dynCompany = [PSCustomObject]@{ SkuPartNumber = $script:ulDyn; AppliesTo = 'Company' }
        Test-SkuIsUnassessedApp -Sku $script:ulDyn -SubscribedSkus @($dynCompany) -SkuData $script:ulSku | Should -BeFalse -Because 'the tenant-level test wins over the Dynamics pattern'
        Test-SkuIsAssessable -Sku $script:ulDyn -SubscribedSkus @($dynCompany) -SkuData $script:ulSku | Should -BeFalse
    }
    It 'is exactly the join of the two predicates over every priced part number in the catalogue, and the join is not empty' {
        $disagree = 0; $notAssessable = 0; $checked = 0
        foreach ($sku in @($script:ulSku.MonthlyPrices.Keys)) {
            $expected = -not ((Test-SkuIsTenantLevel -Sku $sku -SkuData $script:ulSku) -or (Test-SkuIsUnassessedApp -Sku $sku -SkuData $script:ulSku))
            $got = Test-SkuIsAssessable -Sku $sku -SkuData $script:ulSku
            $checked++
            if ($got -ne $expected) { $disagree++ }
            if (-not $got) { $notAssessable++ }
        }
        $checked | Should -BeGreaterThan 200
        $disagree | Should -Be 0
        $notAssessable | Should -BeGreaterThan 10 -Because 'non-vacuity: the catalogue prices licences this predicate keeps out of a figure'
    }
}

Describe 'Get-UnassessedLicenceClause -- the one sentence a card adds for a licence it holds and does not assess' {
    BeforeAll {
        function script:New-UlClauseCtx {
            param([string[]]$Held, [decimal]$Annual, [decimal]$AnnualCost = 0)
            $c = [UserContext]::new()
            $c.UnassessedSkus = [string[]]$Held; $c.UnassessedAnnualCost = $Annual; $c.AnnualCost = $AnnualCost
            return $c
        }
    }
    It 'is empty when there is nothing to say: no context, no cost, no licences, or the properties are absent' {
        Get-UnassessedLicenceClause -Ctx $null | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 0) | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @() -Annual 1092) | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx ([PSCustomObject]@{ SkuList = @('SPE_E3') }) | Should -BeExactly '' -Because 'a hand-built context lacks both properties'
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092) | Should -Not -BeExactly '' -Because 'CONTROL: the same context with a cost speaks'
    }
    It 'words one licence in the singular and says "also" only when the account has a cost of its own' {
        $figure = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $alone = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092)
        $alone | Should -BeExactly " The account holds 1 Dynamics 365 license ($figure) that this audit counts in spend and does not assess, so no figure is quoted for it."
        $beside = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04)
        $beside | Should -BeExactly " The account also holds 1 Dynamics 365 license ($figure) that this audit counts in spend and does not assess, so it is not in this figure."
    }
    It 'words several in the plural, and counts only the licences that carry a price' {
        $figure = "$($script:ulEur)$((1174.8d).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $two = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, 'DYN365_BUSCENTRAL_TEAM_MEMBER') -Annual 1174.8 -AnnualCost 100)
        $two | Should -BeExactly " The account also holds 2 Dynamics 365 licenses ($figure) that this audit counts in spend and does not assess, so they are not in this figure."
        $withUnpriced = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, $script:ulDynUnpriced) -Annual 1092 -AnnualCost 100)
        $withUnpriced | Should -BeLike ' The account also holds 1 Dynamics 365 license (*' -Because 'the unpriced Premium licence is named by Get-UnpricedLicenseClause, not counted here'
    }
    It 'says no figure is quoted for the licence when the account has no Microsoft 365 cost of its own, in the singular and the plural: "not in this figure" would point at a figure the card does not have' {
        # A Dynamics-only account (AnnualCost 0) books nothing and its card has no money sentence (030 and 125 say "No Microsoft 365 license cost is
        # involved."), so the "also holds" tail is replaced together with the word "also". The controls are the neighbouring Its, which keep the old tail.
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $two = "$($script:ulEur)$((1174.8d).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $single = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0)
        $single | Should -BeExactly " The account holds 1 Dynamics 365 license ($one) that this audit counts in spend and does not assess, so no figure is quoted for it."
        $several = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, 'DYN365_BUSCENTRAL_TEAM_MEMBER') -Annual 1174.8 -AnnualCost 0)
        $several | Should -BeExactly " The account holds 2 Dynamics 365 licenses ($two) that this audit counts in spend and does not assess, so no figure is quoted for them."
        $single | Should -Not -BeLike '*not in this figure*'
        $several | Should -Not -BeLike '*not in this figure*'
        # The switch is the sign of the cost: one cent of Microsoft 365 cost of its own brings back "also" and the old tail.
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0.01) |
            Should -BeExactly " The account also holds 1 Dynamics 365 license ($one) that this audit counts in spend and does not assess, so it is not in this figure."
    }
    It 'the parenthetical form follows the same switch: no cost of its own ends "so no figure is quoted for it)" (or "for them)"), a cost of its own keeps "not in this figure)"' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $two = "$($script:ulEur)$((1174.8d).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $single = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -Inline
        $single | Should -BeExactly " (the account holds 1 Dynamics 365 license at $one that this audit counts in spend and does not assess, so no figure is quoted for it)"
        $several = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, 'DYN365_BUSCENTRAL_TEAM_MEMBER') -Annual 1174.8 -AnnualCost 0) -Inline
        $several | Should -BeExactly " (the account holds 2 Dynamics 365 licenses at $two that this audit counts in spend and does not assess, so no figure is quoted for them)"
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) -Inline |
            Should -BeExactly " (the account also holds 1 Dynamics 365 license at $one that this audit counts in spend and does not assess, so it is not in this figure)"
    }
    It 'has a parenthetical form for the card that has no sentence to spare: a leading space, no full stop' {
        $figure = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $inline = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) -Inline
        $inline | Should -BeExactly " (the account also holds 1 Dynamics 365 license at $figure that this audit counts in spend and does not assess, so it is not in this figure)"
    }
    It 'carries no label the dashboards lift as a card''s figure, so a trailing money sentence stays the badge' {
        $clause = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100)
        $clause | Should -Not -Match '(?i)(potential|annual) (savings|cost)\s*:'
        $clause | Should -Not -Match '(?i)savings'
    }
    It '-Claimed words a card that BOOKS the licence: the same sentence, the same "also holds" / "holds" switch and the same plural, with the tail "included in this figure because" and the route''s own evidence (-Reason)' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $two = "$($script:ulEur)$((1174.8d).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $reason = $script:ulReasonRecord
        $tail = "included in this figure because $reason"
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04) -Claimed -Reason $reason |
            Should -BeExactly " The account also holds 1 Dynamics 365 license ($one), $tail."
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -Claimed -Reason $reason |
            Should -BeExactly " The account holds 1 Dynamics 365 license ($one), $tail." -Because 'no Microsoft 365 cost of its own: "holds", never "also holds" of nothing'
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, 'DYN365_BUSCENTRAL_TEAM_MEMBER') -Annual 1174.8 -AnnualCost 100) -Claimed -Reason $reason |
            Should -BeExactly " The account also holds 2 Dynamics 365 licenses ($two), $tail."
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0.01) -Claimed -Reason $reason |
            Should -BeExactly " The account also holds 1 Dynamics 365 license ($one), $tail." -Because 'the switch is the sign of the cost: one cent brings back "also"'
    }
    It '-Claimed -Inline is the parenthetical of the card that has no sentence to spare: a leading space, the figure with "at", no full stop' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $tail = "included in this figure because $($script:ulReasonDisabled)"
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04) -Claimed -Inline -Reason $script:ulReasonDisabled |
            Should -BeExactly " (the account also holds 1 Dynamics 365 license at $one, $tail)"
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -Claimed -Inline -Reason $script:ulReasonDisabled |
            Should -BeExactly " (the account holds 1 Dynamics 365 license at $one, $tail)"
    }
    It '-Claimed is empty when there is nothing to say, exactly like the not-assessed wording, and the not-assessed wording is untouched by the switch existing' {
        Get-UnassessedLicenceClause -Ctx $null -Claimed | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 0) -Claimed | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @() -Annual 1092) -Claimed -Inline | Should -BeExactly ''
        Get-UnassessedLicenceClause -Ctx ([PSCustomObject]@{ SkuList = @('SPE_E3') }) -Claimed | Should -BeExactly ''
        # CONTROL: without the switch the sentence is the one the not-claiming cards carry, to the byte.
        Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) |
            Should -BeLike ' The account also holds 1 Dynamics 365 license (*) that this audit counts in spend and does not assess, so it is not in this figure.'
    }
    It '-Claimed keeps the splitter rules of the not-claimed wording: no semicolon, no sentence that opens on a pronoun, no label the euro badge lifts, and it never says the licence is outside the figure' {
        foreach ($reason in @($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled, '')) {
            foreach ($form in @(
                (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) -Claimed -Reason $reason),
                (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -Claimed -Reason $reason),
                (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) -Claimed -Inline -Reason $reason))) {
                $form | Should -Not -Match ';'
                $form.TrimStart().TrimStart([char]'(') | Should -Not -Match '^(It|Its|This|That|These|Those|They|Their)\b'
                $form | Should -Not -Match '(?i)(potential|annual|estimated) (savings|cost|waste)\s*:'
                $form | Should -Not -Match '(?i)savings'
                $form | Should -Not -BeLike '*does not assess*'
                $form | Should -Not -BeLike '*not in this figure*'
                $form | Should -BeLike '*included in this figure because the account*'
                if ($reason -eq $script:ulReasonRecord) {
                    $form | Should -BeLike '*included in this figure because the account shows no sign-in on record*' -Because '030''s evidence is the record, by design (the second fix round)'
                } else {
                    $form | Should -Not -BeLike '*no sign-in on record*' -Because 'only 030''s evidence is the record: 040''s and 010''s, and the route-neutral fallback, never say a sign-in is missing from it (the first fix round)'
                }
            }
        }
        # The dashboards' sentence splitter cuts at a full stop followed by a capital: the claimed sentence is ONE sentence (its comma is not a cut).
        $sentence = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 100) -Claimed -Reason $script:ulReasonDormant
        @([regex]::Split($sentence.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])')).Count | Should -Be 1
    }
    It 'names the route''s OWN evidence in the sentence and in the parenthetical: no sign-in on record (030), no recent interactive sign-in (040), disabled (010) -- and only 030''s says a sign-in is missing from the record (the second fix round)' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $ctx = New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04
        foreach ($reason in @($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled)) {
            $sentence = Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $reason
            $sentence | Should -BeExactly " The account also holds 1 Dynamics 365 license ($one), included in this figure because $reason."
            $parenthetical = Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason $reason
            $parenthetical | Should -BeExactly " (the account also holds 1 Dynamics 365 license at $one, included in this figure because $reason)"
            if ($reason -eq $script:ulReasonRecord) {
                ($sentence + $parenthetical) | Should -BeLike '*because the account shows no sign-in on record*' -Because '030''s card calls a missing record ambiguous before April 2020, so its claim is record-based and true in every branch'
            } else {
                ($sentence + $parenthetical) | Should -Not -BeLike '*no sign-in on record*' -Because 'a dormant card prints its last sign-in two sentences earlier, and a disabled account may have signed in yesterday'
            }
        }
        @(@($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled) | Sort-Object -Unique).Count | Should -Be 3 -Because 'three routes, three different pieces of evidence: a route cannot borrow another''s unnoticed'
    }
    It 'a blank or missing -Reason falls back to the route-neutral "the account is not in use" and NEVER throws: this runs inside a scenario Evaluate, where an exception deletes the whole assessment' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $ctx = New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04
        $fallback = " The account also holds 1 Dynamics 365 license ($one), included in this figure because the account is not in use."
        $fallbackInline = " (the account also holds 1 Dynamics 365 license at $one, included in this figure because the account is not in use)"
        { Get-UnassessedLicenceClause -Ctx $ctx -Claimed } | Should -Not -Throw
        Get-UnassessedLicenceClause -Ctx $ctx -Claimed | Should -BeExactly $fallback -Because 'omitted'
        Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline | Should -BeExactly $fallbackInline -Because 'omitted, parenthetical'
        foreach ($blank in @('', '   ', $null, '.', ' . ', "`t")) {
            { Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $blank } | Should -Not -Throw
            Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $blank | Should -BeExactly $fallback -Because "a blank reason ('$blank')"
            Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason $blank | Should -BeExactly $fallbackInline
        }
        $fallback | Should -Not -BeLike '*because .*' -Because 'a sentence that ends "because ." is the failure this fallback exists to prevent'
        $fallbackInline | Should -Not -BeLike '*because )*'
    }
    It '-Reason loses its surrounding blanks and a trailing full stop (the sentence adds its own), and is read only with -Claimed' {
        $ctx = New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04
        Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason "  $($script:ulReasonDisabled).  " | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $script:ulReasonDisabled)
        Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason "$($script:ulReasonDisabled)." | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason $script:ulReasonDisabled)
        # CONTROL: without -Claimed the reason is ignored, and the sentence is the not-claimed one
        Get-UnassessedLicenceClause -Ctx $ctx -Reason $script:ulReasonDisabled | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx)
        Get-UnassessedLicenceClause -Ctx $ctx -Reason $script:ulReasonDisabled | Should -BeLike '*that this audit counts in spend and does not assess*'
    }
    It 'beside a BOOKED claim (a prior with a Savings above 0 and the claim marker) the card that does not claim says the licence is already included in that removal: the same "also holds" / "holds" switch, the singular and the plural, in the sentence and in the parenthetical -- and never that it is not in the figure (the first fix round)' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $two = "$($script:ulEur)$((1174.8d).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $whole = 'already included in the whole-account removal another assessment books for this account'
        $booked = $script:ulBookedPriors
        $forms = @(
            (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04) -PriorResults $booked),
            (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -PriorResults $booked),
            (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn, 'DYN365_BUSCENTRAL_TEAM_MEMBER') -Annual 1174.8 -AnnualCost 100) -PriorResults $booked),
            (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04) -Inline -PriorResults $booked),
            (Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 0) -Inline -PriorResults $booked))
        $forms[0] | Should -BeExactly " The account also holds 1 Dynamics 365 license ($one), $whole, so it is not counted again here."
        $forms[1] | Should -BeExactly " The account holds 1 Dynamics 365 license ($one), $whole, so it is not counted again here." -Because 'no cost of its own: "holds", never "also holds" of nothing'
        $forms[2] | Should -BeExactly " The account also holds 2 Dynamics 365 licenses ($two), $whole, so they are not counted again here."
        $forms[3] | Should -BeExactly " (the account also holds 1 Dynamics 365 license at $one, $whole)"
        $forms[4] | Should -BeExactly " (the account holds 1 Dynamics 365 license at $one, $whole)"
        foreach ($form in $forms) {
            $form | Should -Not -BeLike '*does not assess*'
            $form | Should -Not -BeLike '*not in this figure*'
            $form | Should -Not -BeLike '*no figure is quoted*'
        }
    }
    It 'without a booked claim the sentence is today''s, to the byte: no priors, an empty set, a claimer that books nothing (Savings 0), a rec that books money but carries no marker, a marker that is not above 0' {
        $one = "$($script:ulEur)$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))/yr"
        $ctx = New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04
        $today = " The account also holds 1 Dynamics 365 license ($one) that this audit counts in spend and does not assess, so it is not in this figure."
        Get-UnassessedLicenceClause -Ctx $ctx | Should -BeExactly $today -Because 'non-vacuity: this is the sentence the other cases are compared with'
        foreach ($priors in @(
                $null, @{}, @{ NEVER_SIGNED_IN = @() },
                (New-UlPrior -Savings 0),                          # stamped, books nothing
                (New-UlPrior -Claim $null),                        # books money, no marker
                (New-UlPrior -Claim ([decimal]0)),
                (New-UlPrior -Claim ([decimal]-5)),
                (New-UlPrior -Claim 'not-a-number'))) {
            Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priors | Should -BeExactly $today
            Get-UnassessedLicenceClause -Ctx $ctx -Inline -PriorResults $priors | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Inline)
        }
    }
    It 'a -Claimed sentence never reads the priors: it IS the claim' {
        $ctx = New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost 476.04
        Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $script:ulReasonRecord -PriorResults $script:ulBookedPriors |
            Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $script:ulReasonRecord)
    }
    It 'the booked-claim sentence keeps the splitter rules of the other two: no semicolon, no sentence that opens on a pronoun, no label the euro badge lifts, ONE sentence' {
        foreach ($cost in @(0, 100)) {
            foreach ($inline in @($false, $true)) {
                $form = Get-UnassessedLicenceClause -Ctx (New-UlClauseCtx -Held @($script:ulDyn) -Annual 1092 -AnnualCost $cost) -Inline:$inline -PriorResults $script:ulBookedPriors
                $form | Should -Not -BeNullOrEmpty
                $form | Should -Not -Match ';'
                $form.TrimStart().TrimStart([char]'(') | Should -Not -Match '^(It|Its|This|That|These|Those|They|Their)\b'
                $form | Should -Not -Match '(?i)(potential|annual|estimated) (savings|cost|waste)\s*:'
                $form | Should -Not -Match '(?i)savings'
                @([regex]::Split($form.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])')).Count | Should -Be 1
            }
        }
    }
}

Describe 'Get-PaidSkuStack -- a licence the audit counts aside is not part of what a figure covers' {
    BeforeAll {
        function script:Get-UlStack {
            param([string[]]$Skus)
            $ctx = [UserContext]::new(); $ctx.SkuList = [string[]]$Skus
            $assigned = Get-PaidSkuStack -Ctx $ctx -Tenant @{ SkuData = $script:ulSku }
            return , @($assigned)
        }
    }
    It 'leaves out a priced Dynamics 365 app licence and a priced tenant-level part number, and keeps every ordinary paid licence in order' {
        $stack = Get-UlStack @('SPE_E3', $script:ulDyn, 'POWER_BI_PRO', $script:ulStorage)
        $stack | Should -Be @('SPE_E3', 'POWER_BI_PRO')
    }
    It 'keeps a Dynamics licence that has NO price: it is paid at an unknown price like any unpriced licence (PR #207), and the removal takes it away' {
        (Get-SkuMonthlyPrice $script:ulDynUnpriced) | Should -Be 0 -Because 'non-vacuity'
        $stack = Get-UlStack @('SPE_E3', $script:ulDynUnpriced)
        $stack | Should -Be @('SPE_E3', $script:ulDynUnpriced)
    }
    It 'a Dynamics-only seat claims nothing; the same seat on an unpriced Dynamics licence still claims it' {
        $dynOnly = Get-UlStack @($script:ulDyn)
        @($dynOnly).Count | Should -Be 0
        $unpricedOnly = Get-UlStack @($script:ulDynUnpriced)
        @($unpricedOnly).Count | Should -Be 1
    }
    It 'fails open the same way when the free set cannot be read: the whole list minus the licences counted aside' {
        $ctx = [UserContext]::new(); $ctx.SkuList = [string[]]@('SPE_E3', $script:ulDyn, 'FLOW_FREE')
        $noFree = Get-PaidSkuStack -Ctx $ctx -Tenant @{}
        @($noFree) | Should -Be @('SPE_E3', 'FLOW_FREE') -Because 'the free licence stays (the free set was unreadable) and the priced Dynamics licence goes'
    }
}

Describe 'Add-UnassessedLicenceClaim -- a whole-account removal that rests on sign-in evidence alone claims the Dynamics 365 licence (owner decision 2026-10-12, the second one)' {
    BeforeAll {
        # A real seat (the grid's, built the way the worker builds it) supplies the context; the rec is a Tier-1 whole-stack removal.
        function script:New-UlCtx {
            param([string[]]$Skus)
            return (New-UlSeat -Shape 'nonGuestNever' -Skus $Skus).Ctx
        }
        function script:New-UlRec {
            param([decimal]$Savings = 0, [string[]]$Stamp = @(), [int]$Tier = 1)
            $r = [Recommendation]::new()
            $r.Tag = 'NEVER_SIGNED_IN'; $r.Tier = $Tier; $r.Savings = $Savings; $r.Confidence = 'High'; $r.Priority = 30
            if (@($Stamp).Count -gt 0) { $r.Metadata['FlaggedSkus'] = [string[]]$Stamp }
            return $r
        }
        $script:ulMarketing = 'D365_MARKETING_USER'   # the legacy Marketing user licence: a Dynamics part number priced 0.00
    }
    It 'adds the licence''s yearly price to the figure, appends it to the stamp the rec already carries, writes the marker and returns the claimed sentence' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
        $sentence = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku -Reason $script:ulReasonRecord
        $sentence | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Reason $script:ulReasonRecord) -Because 'the helper returns the -Claimed sentence, built in the one place'
        $sentence | Should -BeLike " The account also holds 1 Dynamics 365 license (*), included in this figure because $($script:ulReasonRecord)."
        $rec.Savings | Should -Be 1568.04d -Because '476.04 + 91.00 x 12'
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDyn) -Because 'APPENDED to the stamp the rec carried'
        $rec.Metadata['ClaimsUnassessedCost'] | Should -Be 1092.00
        $rec.Metadata['ClaimsUnassessedCost'] | Should -BeOfType [decimal]
        $rec.Tier | Should -Be 1 -Because 'the helper changes the figure, the stamp and the marker, nothing else'
        $rec.Confidence | Should -Be 'High'
    }
    It 'a rec with NO stamp gets the WHOLE paid stack plus the licence, never the licence alone: that would narrow the claim and release every consumer of the Microsoft 365 licences (the convention trap)' {
        $ctx = New-UlCtx @('SPE_E3', 'POWER_BI_PRO', $script:ulDyn)
        $rec = New-UlRec -Savings 621.24
        $null = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', 'POWER_BI_PRO', $script:ulDyn)
        # the consumer's view: Get-PriorClaimedSkus over a Tier-1 rec with this stamp still names every Microsoft 365 licence
        $claimed = Get-PriorClaimedSkus -PriorResults @{ NEVER_SIGNED_IN = @($rec) }
        $claimed | Should -Contain 'SPE_E3'
        $claimed | Should -Contain 'POWER_BI_PRO'
        $claimed | Should -Contain $script:ulDyn
        # CONTROL: the stamp this convention exists to prevent
        $narrow = New-UlRec -Savings 1092.00 -Stamp @($script:ulDyn)
        $narrowClaimed = Get-PriorClaimedSkus -PriorResults @{ NEVER_SIGNED_IN = @($narrow) }
        $narrowClaimed | Should -Not -Contain 'SPE_E3' -Because 'non-vacuity: a stamp that named only the licence would release the suite'
    }
    It 'a Tier-1 rec at Savings 0 gets the AnnualCost made explicit: the row builder reads 0 as "the full AnnualCost" and would otherwise lose the licence' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        $rec = New-UlRec -Savings 0
        $null = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        $rec.Savings | Should -Be 1568.04d -Because '0 stands for the AnnualCost (476.04), plus the licence'
    }
    It 'a Dynamics-only account books the licence alone: 0 + the yearly price, and the stamp is the licence (the paid stack is empty)' {
        $ctx = New-UlCtx @($script:ulDyn)
        $ctx.AnnualCost | Should -Be 0 -Because 'non-vacuity'
        $rec = New-UlRec -Savings 0
        $sentence = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        $rec.Savings | Should -Be 1092.00
        @($rec.Metadata['FlaggedSkus']) | Should -Be @($script:ulDyn)
        $sentence | Should -BeLike ' The account holds 1 Dynamics 365 license (*), included in this figure because*' -Because '"holds" and not "also holds" of nothing'
    }
    It 'stamps and prices only the licences that carry a price: an unpriced Dynamics licence beside a priced one is named by neither the stamp nor the figure' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn, $script:ulDynUnpriced)
        $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3', $script:ulDynUnpriced)
        $null = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        $rec.Savings | Should -Be 1568.04d -Because 'the unpriced licence adds no money'
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDynUnpriced, $script:ulDyn) -Because 'the stamp the rec carried (an unpriced licence is paid, PR #207) plus the priced one'
    }
    It 'the 0.00 legacy Marketing licence is never stamped and never adds money, and on its own it claims nothing at all' {
        (Get-SkuMonthlyPrice $script:ulMarketing) | Should -Be 0 -Because 'non-vacuity'
        $beside = New-UlCtx @('SPE_E3', $script:ulDyn, $script:ulMarketing)
        $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
        $sentence = Add-UnassessedLicenceClaim -Rec $rec -Ctx $beside -SkuData $script:ulSku
        $rec.Savings | Should -Be 1568.04d
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDyn)
        @($rec.Metadata['FlaggedSkus']) | Should -Not -Contain $script:ulMarketing
        $sentence | Should -BeLike ' The account also holds 1 Dynamics 365 license (*' -Because 'the sentence counts the licences with a price'
        # alone: nothing is claimed, the rec is untouched
        $alone = New-UlCtx @('SPE_E3', $script:ulMarketing)
        $untouched = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
        Add-UnassessedLicenceClaim -Rec $untouched -Ctx $alone -SkuData $script:ulSku | Should -BeExactly ''
        $untouched.Savings | Should -Be 476.04
        $untouched.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse
    }
    It 'an account with no Dynamics licence is left exactly as it was: the sentence is empty and neither the figure, the stamp nor the marker moves' {
        $ctx = New-UlCtx @('SPE_E3')
        $rec = New-UlRec -Savings 476.04
        Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku | Should -BeExactly ''
        $rec.Savings | Should -Be 476.04
        $rec.Metadata.Count | Should -Be 0
        # a tenant-level part number is not a Dynamics app licence and is never claimed
        $storage = New-UlCtx @('SPE_E3', $script:ulStorage)
        $rec2 = New-UlRec -Savings 476.04
        Add-UnassessedLicenceClaim -Rec $rec2 -Ctx $storage -SkuData $script:ulSku | Should -BeExactly ''
        $rec2.Metadata.Count | Should -Be 0
        # the Customer Insights base plan is a Dynamics part number that belongs to the tenant, not to a user
        $plan = New-UlCtx @('SPE_E3', 'DYN365_CUSTOMER_INSIGHTS_BASE')
        $rec3 = New-UlRec -Savings 476.04
        Add-UnassessedLicenceClaim -Rec $rec3 -Ctx $plan -SkuData $script:ulSku | Should -BeExactly ''
        $rec3.Savings | Should -Be 476.04
    }
    It 'a second call changes nothing: the marker stops a double claim, and the sentence is still returned' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
        $first = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        $second = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        $second | Should -BeExactly $first
        $rec.Savings | Should -Be 1568.04d
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDyn)
    }
    It 'never names a part number twice, whatever the spelling of the case' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3', $script:ulDyn.ToLowerInvariant())
        $null = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku
        @($rec.Metadata['FlaggedSkus']).Count | Should -Be 2
    }
    It '-Inline returns the parenthetical and claims exactly the same' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        $plain = New-UlRec -Savings 476.04
        $inline = New-UlRec -Savings 476.04
        $null = Add-UnassessedLicenceClaim -Rec $plain -Ctx $ctx -SkuData $script:ulSku -Reason $script:ulReasonDisabled
        $parenthetical = Add-UnassessedLicenceClaim -Rec $inline -Ctx $ctx -SkuData $script:ulSku -Inline -Reason $script:ulReasonDisabled
        $parenthetical | Should -BeExactly (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason $script:ulReasonDisabled)
        $parenthetical | Should -BeLike " (the account also holds*, included in this figure because $($script:ulReasonDisabled))"
        $inline.Savings | Should -Be $plain.Savings
        @($inline.Metadata['FlaggedSkus']) | Should -Be @($plain.Metadata['FlaggedSkus'])
        $inline.Metadata['ClaimsUnassessedCost'] | Should -Be $plain.Metadata['ClaimsUnassessedCost']
    }
    It 'hands the route''s reason to the sentence it returns, in both forms; a blank or missing reason takes the route-neutral fallback and the claim still happens (the first fix round)' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        foreach ($reason in @($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled)) {
            $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
            Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku -Reason $reason | Should -BeLike "* included in this figure because $reason."
            $rec.Savings | Should -Be 1568.04d
            $recInline = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
            Add-UnassessedLicenceClaim -Rec $recInline -Ctx $ctx -SkuData $script:ulSku -Reason $reason -Inline | Should -BeLike "* included in this figure because $reason)"
        }
        foreach ($blank in @($null, '', '   ')) {
            $rec = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
            $sentence = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx -SkuData $script:ulSku -Reason $blank
            $sentence | Should -BeLike '* included in this figure because the account is not in use.'
            $rec.Savings | Should -Be 1568.04d -Because 'a missing reason costs a sentence its evidence, never the claim'
            $rec.Metadata['ClaimsUnassessedCost'] | Should -Be 1092.00
        }
        $omitted = New-UlRec -Savings 476.04 -Stamp @('SPE_E3')
        Add-UnassessedLicenceClaim -Rec $omitted -Ctx $ctx -SkuData $script:ulSku | Should -BeLike '* included in this figure because the account is not in use.'
    }
    It 'a null rec, a null context or a context without the Dynamics properties is not a claim' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn)
        Add-UnassessedLicenceClaim -Rec $null -Ctx $ctx | Should -BeExactly ''
        Add-UnassessedLicenceClaim -Rec (New-UlRec -Savings 1) -Ctx $null | Should -BeExactly ''
        $bare = New-UlRec -Savings 476.04
        Add-UnassessedLicenceClaim -Rec $bare -Ctx ([PSCustomObject]@{ SkuList = @('SPE_E3') }) | Should -BeExactly ''
        $bare.Savings | Should -Be 476.04
        $bare.Metadata.Count | Should -Be 0
    }
    It 'works without a catalogue handed in: the stamp is then the whole SkuList minus the licences counted aside, plus the licence' {
        $ctx = New-UlCtx @('SPE_E3', $script:ulDyn, 'FLOW_FREE')
        $rec = New-UlRec -Savings 476.04
        $null = Add-UnassessedLicenceClaim -Rec $rec -Ctx $ctx
        @($rec.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', 'FLOW_FREE', $script:ulDyn) -Because 'Get-PaidSkuStack fails open to the whole list when the free set cannot be read'
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# 2. The sites. Each Describe is one scenario; each case is a Dynamics-bearing seat against its CONTROL (the same seat without the
#    licence), and where a figure moves for an ordinary add-on a CONTROL that proves the guard skips only what it should.
# ---------------------------------------------------------------------------------------------------------------------------------------

Describe '160-RoomEquipment -- a room that holds a Dynamics 365 licence' {
    BeforeAll {
        $script:rmBase = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3')
        $script:rmCtl = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus $script:rmBase
        $script:rmDyn = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus ($script:rmBase + $script:ulDyn)
        $script:rmClause = Get-UlClause -Skus ($script:rmBase + $script:ulDyn)
    }
    It 'books the same reclaim as the room without it, and claims only the licence the figure holds' {
        $script:rmCtl.Savings | Should -Be 476.04d -Because 'non-vacuity: the control books the E3 reclaim'
        $script:rmDyn.Savings | Should -Be 476.04d -Because 'the 91.00 a month is in no figure (it was booked on the first sweep of the cost split)'
        $script:rmDyn.Tier | Should -Be $script:rmCtl.Tier
        $script:rmDyn.Confidence | Should -Be $script:rmCtl.Confidence
        @($script:rmCtl.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3')
        @($script:rmDyn.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3') -Because 'a licence the figure does not hold is not claimed'
    }
    It 'says the licence is held and not in the figure BEFORE the money sentence, which stays last' {
        $script:rmClause | Should -Not -BeNullOrEmpty
        $money = " Potential annual savings: $($script:ulEur)$($script:rmDyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))"
        $script:rmDyn.Text.EndsWith($money) | Should -BeTrue
        $script:rmDyn.Text.Contains("$($script:rmClause)$money") | Should -BeTrue
        $script:rmDyn.Text.Replace($script:rmClause, '').Replace("; $($script:ulDynName)", '') | Should -BeExactly $script:rmCtl.Text -Because 'the card is the control, plus the Dynamics licence in the list of what the room carries and the clause'
    }
    It 'CONTROL: an ordinary add-on beside the suite is part of the reclaim and is claimed' {
        $pbi = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus ($script:rmBase + 'POWER_BI_PRO')
        $pbi.Savings | Should -Be 621.24d -Because '(39.67 + 12.10) x 12'
        @($pbi.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', 'POWER_BI_PRO')
    }
    It 'the same on the closed-negative arm: a DISABLED room holding the suite and a Dynamics licence' {
        $off = @{ IsAccountEnabled = $false }
        $ctl = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('SPE_E3') -Override $off
        $dyn = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('SPE_E3', $script:ulDyn) -Override $off
        $ctl.Savings | Should -Be 476.04d -Because 'non-vacuity: this arm books the E3 reclaim'
        $dyn.Savings | Should -Be 476.04d
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3')
        $clause = Get-UlClause -Skus @('SPE_E3', $script:ulDyn)
        $dyn.Text.Contains("$clause Potential annual savings:") | Should -BeTrue
        $dyn.Text.Replace($clause, '').Replace("; $($script:ulDynName)", '') | Should -BeExactly $ctl.Text
    }
    It 'a Dynamics licence beside the room licence ALONE is a review with no figure: the clause takes the place of "no pricing data"' {
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', $script:ulDyn)
        $card.Savings | Should -Be 0
        $card.Confidence | Should -Be 'Review'
        $card.Text | Should -Not -BeLike '*no pricing data*' -Because 'the licence HAS a price; it is not assessed'
        $card.Text.Contains((Get-UlClause -Skus @('Microsoft_Teams_Rooms_Pro', $script:ulDyn))) | Should -BeTrue
    }
    It 'CONTROL: an UNPRICED Dynamics licence keeps the legacy sentence and gets no clause' {
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', $script:ulDynUnpriced)
        $card.Text | Should -BeLike '*(no pricing data available for these SKUs -- verify cost before acting)*'
        $card.Text | Should -Not -BeLike '*counts in spend*'
    }
    It 'an ordinary unpriced licence beside a priced Dynamics one is still named as having no pricing data, and the Dynamics one is not' {
        $unpricedName = Resolve-SkuFriendlyName 'Microsoft_365_E3'
        (Get-SkuMonthlyPrice 'Microsoft_365_E3') | Should -Be 0 -Because 'non-vacuity: a named suite with no price row'
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', 'Microsoft_365_E3', $script:ulDyn)
        $card.Text | Should -BeLike "*(no pricing data available for $unpricedName -- verify cost before acting)*"
        $card.Text | Should -Not -BeLike "*(no pricing data available for*$($script:ulDynName)*"
        $card.Text.Contains((Get-UlClause -Skus @('Microsoft_Teams_Rooms_Pro', 'Microsoft_365_E3', $script:ulDyn))) | Should -BeTrue
    }
    It 'a room holding Rooms Pro, an explicitly FREE licence and a Dynamics licence does not name the free licence as lacking pricing data (2026-10-12)' {
        $skus = @('Microsoft_Teams_Rooms_Pro', 'FLOW_FREE', $script:ulDyn)
        (Get-SkuMonthlyPrice 'FLOW_FREE') | Should -Be 0 -Because 'non-vacuity: FLOW_FREE has an explicit 0.00 row'
        $script:ulSku.FreeSkuSet.Contains('FLOW_FREE') | Should -BeTrue -Because 'non-vacuity: it is recognised free, so its price is on file'
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus $skus
        $card.Savings | Should -Be 0 -Because 'the non-room licences are free or not assessed: there is nothing to reclaim'
        $card.Text | Should -BeLike "*also carries $(Resolve-SkuFriendlyName 'FLOW_FREE'); $($script:ulDynName)*" -Because 'non-vacuity: the free licence IS on the card, in the list of what the room carries'
        $card.Text | Should -Not -BeLike '*no pricing data available*' -Because 'a licence with a 0.00 row has its price on file; nothing on this room is lacking one'
        $card.Text.Contains((Get-UlClause -Skus $skus)) | Should -BeTrue -Because 'the clause says the Dynamics licence is held and not in the figure'
    }
    It 'a room holding an unpriced PAID licence beside a free one and a Dynamics one still names the unpriced licence, and only that one (2026-10-12)' {
        $unpricedName = Resolve-SkuFriendlyName 'Microsoft_365_E3'
        (Get-SkuMonthlyPrice 'Microsoft_365_E3') | Should -Be 0 -Because 'non-vacuity: a named suite with no price row'
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', 'Microsoft_365_E3', 'FLOW_FREE', $script:ulDyn)
        $named = [regex]::Match($card.Text, '\(no pricing data available for (?<names>.*?) -- verify cost before acting\)')
        $named.Success | Should -BeTrue -Because 'the licence paid at an unknown price is named'
        $named.Groups['names'].Value | Should -BeExactly $unpricedName -Because 'and only that one: neither the free licence nor the priced Dynamics one'
    }
    It 'a DISABLED room whose only licence is a Dynamics one is given no figure' {
        $card = Get-UlCard -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @($script:ulDyn) -Override @{ IsAccountEnabled = $false }
        $card.Savings | Should -Be 0
        $card.Text | Should -Not -BeLike '*Potential annual savings*'
    }
}

Describe '050-NoActivity -- the right-size of a suite beside a licence the audit counts aside' {
    It 'is the same card, to the byte, as the suite alone when the other licence is a Dynamics 365 app licence' {
        $ctl = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3')
        $dyn = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', $script:ulDyn)
        $ctl.Savings | Should -Be 371.64d -Because 'non-vacuity: the right-size books 30.97 a month'
        $dyn.Savings | Should -Be 371.64d -Because 'the 91.00 was subtracted from a cost it was never in, which took the right-size away (371.64 to 0) and let 135 book the whole licence'
        $dyn.Text | Should -BeExactly $ctl.Text
        $dyn.Metadata['NoActRightsizeSave'] | Should -Be $ctl.Metadata['NoActRightsizeSave']
    }
    It 'and when it is a tenant-level part number' {
        $ctl = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3')
        $stor = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', $script:ulStorage)
        $stor.Savings | Should -Be $ctl.Savings
        $stor.Text | Should -BeExactly $ctl.Text
    }
    It 'CONTROL: an ordinary add-on beside the suite IS carved out of the baseline and named in the card' {
        $pbi = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'POWER_BI_PRO')
        $pbi.Text | Should -BeLike '*the account also holds Power BI Pro, which a suite swap does not replace*excluded from the savings figure*'
        $pbi.Text | Should -BeLike "*$((Get-SkuMonthlyPrice 'POWER_BI_PRO').ToString('N2', [cultureinfo]::InvariantCulture))*"
    }
    It 'a Windows 365 shared-pool part number is neither priced nor named in the Cloud PC carve-out beside a Cloud PC Enterprise licence' {
        $cpc = @{ HasCpcEnterprise = $true }
        $ctl = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E5', 'CPC_E_2C_4GB_128GB') -Override $cpc
        $pool = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E5', 'CPC_E_2C_4GB_128GB', 'Windows_365_S_2vCPU_4GB_128GB') -Override $cpc
        $ctl.Text | Should -BeLike '*which this right-size keeps in place*' -Because 'non-vacuity: the control carves its Cloud PC out'
        $ctl.Text | Should -BeLike "*$((Get-SkuMonthlyPrice 'CPC_E_2C_4GB_128GB').ToString('N2', [cultureinfo]::InvariantCulture))*"
        $pool.Savings | Should -Be $ctl.Savings
        $pool.Text | Should -BeExactly $ctl.Text
    }
    It 'and held alone it carves nothing out: the right-size reads as the suite alone' {
        $cpc = @{ HasCpcEnterprise = $true }
        $ctl = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E5') -Override $cpc
        $pool = Get-UlCard -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E5', 'Windows_365_S_2vCPU_4GB_128GB') -Override $cpc
        $pool.Text | Should -BeExactly $ctl.Text
        $pool.Savings | Should -Be $ctl.Savings
    }
}

Describe '150-CloudPcUtilization -- a Windows 365 shared pool is no user''s Cloud PC' {
    BeforeAll {
        $script:cpUser = 'testuser@contoso.com'
        $script:cpTenant = @{ CloudPcUsageLoaded = $true; LkpCloudPcUsageHours = @{ $script:cpUser = 0.0 }; LkpCloudPcDaysSinceSignIn = @{ $script:cpUser = 30 } }
        $script:cpOverride = @{ HasCpcEnterprise = $true; CpcUsageHours = 0.0; CpcDaysSinceSignIn = 30 }
        function script:Get-UlCpcRecs {
            param([string[]]$Skus)
            $definition = Get-UlDefinition -Tag 'CLOUD_PC'
            $seat = New-UlSeat -Shape 'nonGuestActive' -Skus $Skus -Override $script:cpOverride
            foreach ($k in $script:cpTenant.Keys) { $seat.Tenant[$k] = Copy-UlValue -Value $script:cpTenant[$k] }
            return , @(& $definition.Evaluate $seat.Ctx @{} $seat.Tenant | Where-Object { $null -ne $_ })
        }
    }
    It 'a user holding a Cloud PC Enterprise licence gets the dormant-Cloud-PC card at that licence''s own price' {
        $recs = Get-UlCpcRecs @('SPE_E3', 'CPC_E_2C_8GB_128GB')
        @($recs).Count | Should -Be 1 -Because 'non-vacuity: the control produces a card'
        $recs[0].Tag | Should -Be 'CPC_DORMANT'
        $recs[0].Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'CPC_E_2C_8GB_128GB') * 12, 2))
    }
    It 'a shared-pool part number beside it changes nothing: not the figure, not the card' {
        $ctl = Get-UlCpcRecs @('SPE_E3', 'CPC_E_2C_8GB_128GB')
        $pool = Get-UlCpcRecs @('SPE_E3', 'CPC_E_2C_8GB_128GB', 'Windows_365_S_2vCPU_4GB_128GB')
        @($pool).Count | Should -Be 1
        $pool[0].Savings | Should -Be $ctl[0].Savings
        $pool[0].Text | Should -BeExactly $ctl[0].Text
    }
    It 'held alone it gives the user no Cloud PC card at all: the pool has no per-user usage and its price is a tenant price' {
        (Get-SkuMonthlyPrice 'Windows_365_S_2vCPU_4GB_128GB') | Should -BeGreaterThan 0 -Because 'non-vacuity: it is priced, so an unguarded scenario would book it'
        $recs = Get-UlCpcRecs @('SPE_E3', 'Windows_365_S_2vCPU_4GB_128GB')
        @($recs).Count | Should -Be 0
    }
}

Describe '195-FrankensteinSuite -- the add-ons an F-series stack would fold into E3' {
    BeforeAll {
        $script:frBase = @('SPE_F1', 'OFFICESUBSCRIPTION', 'INTUNE_A', 'AAD_PREMIUM', 'EXCHANGEENTERPRISE', 'ATP_ENTERPRISE')
    }
    It 'reads the same card with a Dynamics 365 licence beside the stack: it is no add-on, and its price is in no total' {
        $ctl = Get-UlCard -Def 'FRANKENSTEIN' -Shape 'nonGuestNoAct' -Skus $script:frBase -Tag 'FRANKENSTEIN_FRONTLINE'
        $dyn = Get-UlCard -Def 'FRANKENSTEIN' -Shape 'nonGuestNoAct' -Skus ($script:frBase + $script:ulDyn) -Tag 'FRANKENSTEIN_FRONTLINE'
        $ctl.Text | Should -BeLike '*in add-ons totals*which meets or exceeds M365 E3*' -Because 'non-vacuity: the control reaches the consolidation card'
        $dyn.Text | Should -BeExactly $ctl.Text
        $dyn.Savings | Should -Be $ctl.Savings
    }
    It 'CONTROL: an ordinary add-on beside the stack that E3 does NOT include changes the card, and is named' {
        $pbi = Get-UlCard -Def 'FRANKENSTEIN' -Shape 'nonGuestNoAct' -Skus ($script:frBase + 'POWER_BI_PRO') -Tag 'FRANKENSTEIN_FRONTLINE'
        $pbi.Text | Should -BeLike '*Excluding Power BI Pro*not included in M365 E3*'
    }
}

Describe '025-NonHumanPremium -- a shared mailbox holding a premium suite beside a licence the audit counts aside' {
    BeforeAll {
        function script:Get-Ul025 {
            param([string[]]$Skus)
            $recs = Get-UlChain -Defs @('SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') -Shape 'nonGuestSharedMbxBig' -Skus $Skus
            return (Get-UlCard -Recs $recs -Tag 'NON_HUMAN_PREMIUM' -Def 'NON_HUMAN_PREMIUM' -Shape 'nonGuestSharedMbxBig' -Skus $Skus)
        }
    }
    It 'books the same figure and claims the same licences with a Dynamics 365 licence beside the suite' {
        $ctl = Get-Ul025 @('ENTERPRISEPACK')
        $dyn = Get-Ul025 @('ENTERPRISEPACK', $script:ulDyn)
        $ctl.Savings | Should -Be 248.16d -Because 'non-vacuity: the control books the suite less Exchange Online Plan 2'
        $dyn.Savings | Should -Be 248.16d
        @($ctl.Metadata['FlaggedSkus']) | Should -Be @('ENTERPRISEPACK')
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @('ENTERPRISEPACK') -Because 'a licence the figure does not hold is not claimed (125 would net its price out of a baseline it was never in)'
    }
    It 'does not say the figure assumes the Dynamics licence is removed; it says the licence is held and not in the figure' {
        $dyn = Get-Ul025 @('ENTERPRISEPACK', $script:ulDyn)
        $clause = Get-UlClause -Skus @('ENTERPRISEPACK', $script:ulDyn)
        $dyn.Text | Should -Not -BeLike "*other priced license(s)*"
        $dyn.Text.Contains($clause) | Should -BeTrue
        $ctl = Get-Ul025 @('ENTERPRISEPACK')
        $dyn.Text.Replace($clause, '') | Should -BeExactly $ctl.Text
        $dyn.Text.Contains("Potential savings: $($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr.") | Should -BeTrue
        $dyn.Text.IndexOf($clause) | Should -BeLessThan $dyn.Text.IndexOf('Potential savings:') -Because 'the money sentence stays last'
    }
    It 'CONTROL: an ordinary priced add-on IS named as removed with the suite and claimed' {
        $visio = Get-Ul025 @('ENTERPRISEPACK', 'VISIOCLIENT')
        $visio.Savings | Should -Be 404.16d
        $visio.Text | Should -BeLike "*other priced license(s) ($(Resolve-SkuFriendlyName 'VISIOCLIENT')) are also removed*"
        @($visio.Metadata['FlaggedSkus']) | Should -Be @('ENTERPRISEPACK', 'VISIOCLIENT')
    }
    It 'beside an ordinary add-on AND a Dynamics licence, only the add-on is named and claimed' {
        $both = Get-Ul025 @('ENTERPRISEPACK', 'VISIOCLIENT', $script:ulDyn)
        $both.Savings | Should -Be 404.16d
        @($both.Metadata['FlaggedSkus']) | Should -Be @('ENTERPRISEPACK', 'VISIOCLIENT')
        $both.Text | Should -BeLike "*other priced license(s) ($(Resolve-SkuFriendlyName 'VISIOCLIENT')) are also removed*"
        $both.Text | Should -Not -BeLike "*$($script:ulDynName)*"
        $both.Text.Contains((Get-UlClause -Skus @('ENTERPRISEPACK', 'VISIOCLIENT', $script:ulDyn))) | Should -BeTrue
    }
}

Describe '130-LegacyServiceAccount -- the legacy-protocol replacement beside a licence the audit counts aside' {
    BeforeAll {
        function script:Get-Ul130 {
            param([string[]]$Skus, [string[]]$Claim = @())
            $stubs = @(); if (@($Claim).Count -gt 0) { $stubs = @(New-UlClaim -Tag 'ZZ_CLAIM' -Sku $Claim -Savings 100) }
            $recs = Get-UlChain -Defs @('LEGACY_SERVICE') -Shape 'exLegacyHold' -Skus $Skus -Stubs $stubs
            return (Get-UlCard -Recs $recs -Tag 'LEGACY_SERVICE' -Def 'LEGACY_SERVICE' -Shape 'exLegacyHold' -Skus $Skus)
        }
    }
    It 'books the same figure with a Dynamics 365 licence beside the suite, and adds the clause after the stack it leaves out' {
        $ctl = Get-Ul130 @('ENTERPRISEPACK')
        $dyn = Get-Ul130 @('ENTERPRISEPACK', $script:ulDyn)
        $ctl.Savings | Should -Be 248.16d -Because 'non-vacuity'
        $dyn.Savings | Should -Be 248.16d
        $clause = Get-UlClause -Skus @('ENTERPRISEPACK', $script:ulDyn)
        $dyn.Text.Contains($clause) | Should -BeTrue -Because 'non-vacuity: the clause is on the card (removing an absent clause changes nothing)'
        $dyn.Text.Replace($clause, '') | Should -BeExactly $ctl.Text
    }
    It 'the sentence about the stack lists the licences the figure compares, and not the Dynamics one' {
        $pbi = Get-Ul130 @('ENTERPRISEPACK', 'POWER_BI_PRO')
        $pbi.Text | Should -BeLike "*compares the account's entire licensing stack (Office 365 E3; Power BI Pro) against the single Exchange plan*" -Because 'non-vacuity: the control lists its stack'
        $both = Get-Ul130 @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn)
        $both.Savings | Should -Be $pbi.Savings
        $both.Text | Should -BeLike "*compares the account's entire licensing stack (Office 365 E3; Power BI Pro) against the single Exchange plan*"
        $clause = Get-UlClause -Skus @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn)
        $both.Text.Contains($clause) | Should -BeTrue -Because 'non-vacuity: the clause is on the card'
        $both.Text.Replace($clause, '') | Should -BeExactly $pbi.Text
    }
    It 'a prior claim on an ordinary add-on is netted out of the figure; a prior claim on the Dynamics licence is not (it was never in the baseline)' {
        $plain = Get-Ul130 @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn)
        $netted = Get-Ul130 @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn) -Claim 'POWER_BI_PRO'
        $onDyn = Get-Ul130 @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn) -Claim $script:ulDyn
        $plain.Savings | Should -Be 393.36d
        $netted.Savings | Should -Be 248.16d -Because 'CONTROL: 393.36 less the 145.20 a year of Power BI Pro that another card already puts forward'
        $onDyn.Savings | Should -Be $plain.Savings -Because 'the 1,092.00 a year of the Dynamics licence is not in the 393.36'
        $onDyn.Text | Should -BeExactly $plain.Text
    }
    It 'a card that nets claims on an ordinary add-on AND the Dynamics licence names only the add-on as already put forward' {
        $skus = @('ENTERPRISEPACK', 'POWER_BI_PRO', $script:ulDyn)
        $both = Get-Ul130 $skus -Claim @('POWER_BI_PRO', $script:ulDyn)
        $only = Get-Ul130 $skus -Claim @('POWER_BI_PRO')
        $both.Savings | Should -Be 248.16d
        $both.Savings | Should -Be $only.Savings
        $both.Text | Should -BeLike "*is already put forward by a separate assessment*"
        $both.Text | Should -BeLike "*for $(Resolve-SkuFriendlyName 'POWER_BI_PRO') is already put forward*"
        $both.Text | Should -Not -BeLike "*$($script:ulDynName); *"
        $both.Text | Should -Not -BeLike "*; $($script:ulDynName) is already*"
        $both.Text | Should -BeExactly $only.Text
    }
}

Describe '125-GuestReview -- a guest whose licence is one the audit counts aside' {
    It 'a guest who holds ONLY a priced Dynamics 365 licence is not a free-SKU guest: no Microsoft 365 licence cost, and the clause' {
        $card = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gNoMbx' -Skus @($script:ulDyn)
        $clause = Get-UlClause -Skus @($script:ulDyn)
        $card.Savings | Should -Be 0
        $card.Text | Should -Not -BeLike '*free SKU only*'
        $card.Text | Should -Not -BeLike '*no financial waste*'
        $card.Text | Should -BeExactly "Guest user with a license assigned. No Microsoft 365 license cost is involved.$clause Review whether the license assignment is intentional."
    }
    It 'CONTROL: a guest with only a free licence still reads "free SKU only -- no financial waste"' {
        $card = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gNoMbx' -Skus @('FLOW_FREE')
        $card.Text | Should -BeExactly 'Guest user with free SKU only -- no financial waste but review whether the license assignment is intentional.'
    }
    It 'CONTROL: a guest with only an UNPRICED Dynamics licence keeps the unpriced-licence clause and gets no unassessed one' {
        $card = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gNoMbx' -Skus @($script:ulDynUnpriced)
        $card.Text | Should -BeLike 'Guest user with a license assigned. No list price is on file for*'
        $card.Text | Should -Not -BeLike '*counts in spend*'
    }
    It 'a priced Dynamics licence beside an unpriced one: both are said, each in its own words' {
        $card = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gNoMbx' -Skus @($script:ulDyn, $script:ulDynUnpriced)
        $card.Text | Should -BeLike 'Guest user with licenses assigned. No list price is on file for*'
        $card.Text.Contains((Get-UlClause -Skus @($script:ulDyn, $script:ulDynUnpriced))) | Should -BeTrue
    }
    It 'the claim netting reads the price of the licences the row holds: a prior claim on the Dynamics licence takes nothing off the figure' {
        $skus = @('SPE_E3', $script:ulDyn)
        $plain = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gMbx' -Skus $skus
        $recs = Get-UlChain -Defs @('GUEST_REVIEW') -Shape 'gMbx' -Skus $skus -Stubs @(New-UlClaim -Tag 'ZZ_CLAIM' -Sku $script:ulDyn -Savings 100)
        $onDyn = Get-UlCard -Recs $recs -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape 'gMbx' -Skus $skus
        $plain.Savings | Should -Be 434.04d -Because 'non-vacuity: 476.04 less the 42.00 Exchange Online Plan 1 replacement'
        $onDyn.Savings | Should -Be $plain.Savings
        $onDyn.Text | Should -BeExactly $plain.Text
    }
    It 'CONTROL: a prior claim on an ordinary add-on IS netted out' {
        $skus = @('SPE_E3', 'POWER_BI_PRO')
        $plain = Get-UlCard -Def 'GUEST_REVIEW' -Shape 'gMbx' -Skus $skus
        $recs = Get-UlChain -Defs @('GUEST_REVIEW') -Shape 'gMbx' -Skus $skus -Stubs @(New-UlClaim -Tag 'ZZ_CLAIM' -Sku 'POWER_BI_PRO' -Savings 100)
        $net = Get-UlCard -Recs $recs -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape 'gMbx' -Skus $skus
        $net.Savings | Should -BeLessThan $plain.Savings
    }
}

Describe '030-NeverSignedIn and 040-Dormant -- a zero cost is not "no financial impact" when the licence is one the audit counts aside' {
    It '030: a never-signed-in account whose only licence is a priced Dynamics 365 one is a cleanup candidate with NO Microsoft 365 licence cost, and it claims the licence (owner decision 2026-10-12, the second one)' {
        $card = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @($script:ulDyn)
        $clause = Get-UlClause -Skus @($script:ulDyn) -Claimed -Reason $script:ulReasonRecord
        $card.Savings | Should -Be 1092.00 -Because 'the leg books the licence it claims: 0 + 91.00 x 12, an explicit figure (a Tier-1 Savings of 0 would be the AnnualCost fallback, which is 0 here)'
        $card.Text | Should -Not -BeLike '*No financial impact*'
        $card.Text | Should -BeLike '*No Microsoft 365 license cost is involved -- cleanup candidate.*'
        $card.Text.Contains("cleanup candidate.$clause") | Should -BeTrue
        $card.Text | Should -Not -BeLike '*does not assess*' -Because 'a claiming card says the licence is in the figure, never that it is not'
    }
    It '030 CONTROL: a free licence still reads "No financial impact -- cleanup candidate."' {
        $card = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @('FLOW_FREE')
        $card.Text | Should -BeLike '*No financial impact -- cleanup candidate.*'
    }
    It '030 CONTROL: an unpriced Dynamics licence alone keeps the unpriced-licence clause and gets no unassessed one' {
        $card = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @($script:ulDynUnpriced)
        $card.Text | Should -BeLike '*No list price is on file for*'
        $card.Text | Should -Not -BeLike '*counts in spend*'
    }
    It '030: a priced Dynamics licence beside an unpriced one is said in its own words after the unpriced clause, and only the priced one is claimed' {
        $card = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus @($script:ulDyn, $script:ulDynUnpriced)
        $clause = Get-UlClause -Skus @($script:ulDyn, $script:ulDynUnpriced) -Claimed -Reason $script:ulReasonRecord
        $card.Text | Should -BeLike '*No list price is on file for*'
        $card.Text.Contains($clause) | Should -BeTrue
        $card.Text.IndexOf('No list price is on file') | Should -BeLessThan $card.Text.IndexOf($clause)
        $card.Savings | Should -Be 1092.00 -Because 'the unpriced licence adds no money; the priced one is the claim'
        @($card.Metadata['FlaggedSkus']) | Should -Be @($script:ulDynUnpriced, $script:ulDyn) -Because 'the unpriced licence is paid at an unknown price (it stays in the paid stack, PR #207) and the priced one is appended by the claim'
    }
    It '030/040: the mixed-price note of the blocked shared-mailbox card says the Dynamics licence is held and not in the quoted figure, byte-twinned' {
        $skus = @('SPE_E3', 'Microsoft_365_E3', $script:ulDyn)
        $mbx = @{ MailboxSizeMB = 60000; EmailReceive = 500 }
        $never = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Skus $skus -Override @{ MailboxSizeMB = 60000; EmailReceive = 500; EmailSend = 0; IsSharedMailbox = $false } -Tag 'SHARED_MBX_CANDIDATE'
        $dormant = Get-UlCard -Def 'DORMANT' -Shape 'nonGuestDormantRecv' -Skus $skus -Override $mbx -Tag 'SHARED_MBX_CANDIDATE'
        $clause = Get-UlClause -Skus $skus
        $note = " The quoted figure covers this account's priced licenses only; 1 held license(s) have no price on record.$clause"
        $never.Text.EndsWith($note) | Should -BeTrue
        $dormant.Text.EndsWith($note) | Should -BeTrue
        $never.Savings | Should -Be 0
        $dormant.Savings | Should -Be 0
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# The Dynamics 365 sentence on every card that BOOKS (owner decision 2026-10-12).
#
# Get-UnassessedLicenceClause had been wired into the mixed-price note of the blocked shared-mailbox card of 030 and 040 only, which renders
# beside a licence with NO price at all. On a normal priced stack the cards that book the full Microsoft 365 cost -- never signed in,
# dormant, the guest removal -- said nothing of the Dynamics licence also held (Microsoft 365 E3 + Dynamics 365 Sales Enterprise: a card
# booking 476.04 never mentioned the 1,092.00 a year beside it). Every Recommendation of 030, 040 and 125 that books (Savings above 0) or is
# Tier 1 now carries the clause EXACTLY ONCE, and the card on the seat without the licence is the same card without it.
#
# WHERE it stands is part of the contract: immediately BEFORE the card's money sentence when it has one (030's and 040's conversion cards end
# on " Potential annual savings: ...", which the dashboards lift into the euro badge only while it is the last sentence; 125's cards carry
# "Potential savings: ..." mid-card), otherwise after the card's last descriptive sentence and ahead of the hold, data-backup and OneDrive
# callouts. Two readings differ BY DESIGN and are pinned as such: the MDO fork's two inline figures (Path A, Path B) are one unit, so the
# clause follows Path B; 040's DORMANT_ADMIN card quotes its figure inside "This represents both unused license spend (...)", so the clause
# follows that sentence -- ahead of it, "This" would point at the Dynamics licence.
# The Savings-0 review cards that quote no figure book nothing and stay as they were. The Savings-0 cards of 125 that speak of EVERY license
# on the account are the exception (adversarial re-read, 2026-10-12): the increment that comes to nothing ("Removing every license on this
# account outright ... would free X/yr in total ...") and the removal already claimed on a guest with no dependency ("This account's licenses
# are already covered by a separate assessment ..."). A Dynamics 365 license the account also holds is in none of those figures, so the
# sentence follows the sentence that makes the claim (ahead of the mailbox sentence and the unmeasured-axes note); the same chain carries it
# on its other branches (the replacement that costs more than the license itself, the licenses already covered by separate assessments).
# ---------------------------------------------------------------------------------------------------------------------------------------
Describe '030-NeverSignedIn, 040-Dormant and 125-GuestReview -- every card that books and does NOT claim the licence says a Dynamics 365 licence is held and not in its figure, exactly once (owner decision 2026-10-12)' {
    # One arm = one seat that reaches one card: the scenario, the card's tag, the grid shape and overrides that reach it, the stack without the
    # Dynamics licence (Base + Extra), the tier the card has, and where the clause stands: Prev is the text directly before it, Next the text
    # directly after it ('<END>' = it ends the text). Lead = the 125 form (no leading space, a trailing one: every piece of 125's cards ends with
    # the space that separates it from the next). Money = the card's money sentence is the last sentence of the text. {E3} stands for the yearly
    # Microsoft 365 E3 figure as invariant N2. Claim = the SKU a prior card claims (125's increment and already-claimed cards exist only
    # beside one), ClaimTag / ClaimSavings / ClaimTier = that prior card (Tier 1 = a whole-stack removal). Zero = the card books nothing (Savings 0,
    # Review): asserted on BOTH twins, so the arm is known to be the Savings-0 card it is named for.
    $ulArm = {
        param([string]$Name, [string]$Def, [string]$Tag, [string]$Shape, [int]$Tier, [string]$Prev, [string]$Next,
              [hashtable]$Override = @{}, [string[]]$Base = @('SPE_E3'), [string[]]$Extra = @(), [string]$Claim = '', [bool]$Lead = $false, [bool]$Money = $false,
              [string]$ClaimTag = 'ZZ_CLAIM', [decimal]$ClaimSavings = 100, [int]$ClaimTier = 2, [bool]$Zero = $false)
        @{ Name = $Name; Def = $Def; Tag = $Tag; Shape = $Shape; Tier = $Tier; Prev = $Prev; Next = $Next; Override = $Override; Base = $Base; Extra = $Extra; Claim = $Claim; Lead = $Lead; Money = $Money
           ClaimTag = $ClaimTag; ClaimSavings = $ClaimSavings; ClaimTier = $ClaimTier; Zero = $Zero }
    }
    $ulRecv = @{ EmailReceive = 500; EmailTotal = 500; EmailSend = 0; MailboxSizeMB = 2000 }
    $ulMdo = @{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
    $ulBlocked = @{ EmailReceive = 500; EmailTotal = 500; EmailSend = 0; MailboxSizeMB = 60000 }
    $ulAuto = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' Non-interactive sign-ins show steady traffic from one application.' }
    $ulData = ' IMPORTANT: this account has data'
    $ulHold = ' CAUTION: this mailbox is on litigation hold'
    $ulBookedArms = @(
        # -- 030-NeverSignedIn (the flat removal is not here: it CLAIMS the licence, see the Describe after this one) --
        (& $ulArm -Name '030 AUTOMATION_ACCOUNT, the non-interactive verdict (Tier 1)' -Def 'NEVER_SIGNED_IN' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestNever' -Tier 1 -Override $ulAuto -Prev '(no user license needed).' -Next $ulData)
        (& $ulArm -Name '030 AUTOMATION_ACCOUNT, the service-account pattern (Tier 1)' -Def 'NEVER_SIGNED_IN' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestNever' -Tier 1 -Override @{ UPN = 'svc_app@contoso.com' } -Prev '(no user license needed).' -Next $ulData)
        (& $ulArm -Name '030 SHARED_MBX_CANDIDATE, conversion (Tier 1, money sentence last)' -Def 'NEVER_SIGNED_IN' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestNever' -Tier 1 -Override $ulRecv -Prev 'primary SMTP and aliases preserved).' -Next ' Potential annual savings:' -Money $true)
        (& $ulArm -Name '030 SHARED_MBX_CANDIDATE, MDO fork (Tier 2, a netted figure)' -Def 'NEVER_SIGNED_IN' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestNever' -Tier 2 -Override ($ulRecv + $ulMdo) -Prev 'potential savings {E3}/yr.' -Next '<END>')
        (& $ulArm -Name '030 SHARED_MBX_CANDIDATE, blocked (books nothing; the clause rides its mixed-price note or the else side)' -Def 'NEVER_SIGNED_IN' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestNever' -Tier 2 -Override $ulBlocked -Prev 'does not raise the 50 GB primary cap).' -Next '<END>')
        (& $ulArm -Name '030 SHARED_MBX_CANDIDATE, blocked beside an unpriced licence (the clause rides the note, once)' -Def 'NEVER_SIGNED_IN' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestNever' -Tier 2 -Override $ulBlocked -Base @('SPE_E3', 'Microsoft_365_E3') -Prev 'held license(s) have no price on record.' -Next '<END>')
        # -- 040-Dormant (neither the base card of a non-admin nor DORMANT_ADMIN is here: both CLAIM the licence) --
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, the non-interactive verdict (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormant' -Tier 1 -Override ($ulAuto + @{ ODTotal = 5; HasAnyActivity = $true }) -Prev 'is appropriate.' -Next $ulData)
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, recent non-interactive sign-in (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormant' -Tier 1 -Override @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09' } -Prev 'on this account.' -Next $ulData)
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, the service-account pattern (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormant' -Tier 1 -Override @{ UPN = 'svc_app@contoso.com' } -Prev 'on this account.' -Next $ulData)
        (& $ulArm -Name '040 SHARED_MBX_CANDIDATE, conversion (Tier 1, money sentence last)' -Def 'DORMANT' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestDormantRecv' -Tier 1 -Override $ulRecv -Prev 'primary SMTP and aliases preserved).' -Next ' Potential annual savings:' -Money $true)
        (& $ulArm -Name '040 SHARED_MBX_CANDIDATE, MDO fork (Tier 2, a netted figure)' -Def 'DORMANT' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestDormantRecv' -Tier 2 -Override ($ulRecv + $ulMdo) -Prev 'potential savings {E3}/yr.' -Next '<END>')
        (& $ulArm -Name '040 SHARED_MBX_CANDIDATE, blocked (books nothing; the clause rides its mixed-price note or the else side)' -Def 'DORMANT' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestDormantRecv' -Tier 2 -Override $ulBlocked -Prev 'does not raise the 50 GB primary cap).' -Next '<END>')
        (& $ulArm -Name '040 SHARED_MBX_CANDIDATE, blocked beside an unpriced licence (the clause rides the note, once)' -Def 'DORMANT' -Tag 'SHARED_MBX_CANDIDATE' -Shape 'nonGuestDormantRecv' -Tier 2 -Override $ulBlocked -Base @('SPE_E3', 'Microsoft_365_E3') -Prev 'held license(s) have no price on record.' -Next '<END>')
        # -- 125-GuestReview: Lead = the clause is spliced without its leading space and with a trailing one --
        (& $ulArm -Name '125 no dependency (Tier 1, no money sentence)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gNoMbx' -Tier 1 -Lead $true -Prev 'The license may be a candidate for removal. ' -Next 'Note: verify the guest does not actively use Power Platform services')
        (& $ulArm -Name '125 swap (Tier 2, a netted figure)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Lead $true -Prev 'is appropriate. ' -Next 'Potential savings:')
        (& $ulArm -Name '125 increment beside a prior claim (Tier 2)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Extra @('POWER_BI_PRO') -Claim 'POWER_BI_PRO' -Lead $true -Prev '/yr. ' -Next 'Potential savings:')
        (& $ulArm -Name '125 covered outright (Tier 1)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gNoMbx' -Tier 1 -Override @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true } -Base @('ENTERPRISEPACK') -Lead $true -Prev 'costed by the licensing-compliance assessment of this account. ' -Next 'Potential savings:')
        # -- 125-GuestReview, the Savings-0 cards that speak of EVERY license on the account (adversarial re-read, 2026-10-12): they book nothing
        #    (Tier 2, Savings 0, Review) and carry the clause directly after the sentence that makes the whole-stack claim. The increment that comes
        #    to nothing is Office 365 E1 with a 60 GB mailbox beside a separate assessment of 33.84 a year (the whole route frees 21.60), once more
        #    with a Conditional Access axis nobody measured (its note follows the clause); the licenses already covered by separate assessments are a
        #    guest beside a Tier-1 never-signed-in removal of the whole stack, with a mailbox (a replacement stack is named) and with a Conditional
        #    Access policy only (none is); the replacement that costs more than the license is a Kiosk-licensed guest whose mailbox replacement is
        #    Kiosk again; the claimed removal is a guest with no dependency beside that same Tier-1 removal. The chain's last two branches (the
        #    defensive copy of the inversion, which the scenario documents as non-discriminating, and the generic hint) have no fixture here and
        #    carry the clause through the same expression. --
        (& $ulArm -Name '125 increment that comes to nothing (Tier 2, Savings 0: "every license ... in total")' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Override @{ MailboxSizeMB = 60000 } -Base @('STANDARDPACK') -Claim 'STANDARDPACK' -ClaimTag 'TEAMS_UNBUNDLING' -ClaimSavings 33.84 -Zero $true -Prev 'so nothing further is booked here.' -Next '<END>')
        (& $ulArm -Name '125 increment that comes to nothing, Conditional Access coverage not measured (Tier 2, Savings 0: the clause stands before the note)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Override @{ MailboxSizeMB = 60000; _Tenant = @{ CaDataLoaded = $false } } -Base @('STANDARDPACK') -Claim 'STANDARDPACK' -ClaimTag 'TEAMS_UNBUNDLING' -ClaimSavings 33.84 -Zero $true -Prev 'so nothing further is booked here.' -Next ' The audit could not read the Conditional Access policy list.')
        (& $ulArm -Name '125 licenses already covered by separate assessments, replacement stack named (Tier 2, Savings 0)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Base @('SPE_E3') -Claim 'SPE_E3' -ClaimTag 'NEVER_SIGNED_IN' -ClaimSavings 476.04 -ClaimTier 1 -Zero $true -Prev 'review those alongside this one before deciding.' -Next '<END>')
        (& $ulArm -Name '125 licenses already covered by separate assessments, no replacement stack (Tier 2, Savings 0, the unmeasured mailbox note follows)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gNoMbxCa' -Tier 2 -Base @('SPE_E3') -Claim 'SPE_E3' -ClaimTag 'NEVER_SIGNED_IN' -ClaimSavings 476.04 -ClaimTier 1 -Zero $true -Prev 'review those alongside this one before deciding.' -Next ' Note: mailbox coverage was not measured on this run')
        (& $ulArm -Name '125 replacement at the same price (Tier 2, Savings 0)' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Base @('EXCHANGEDESKLESS') -Zero $true -Prev 'Exchange Online Kiosk would cost the same as the current license.' -Next '<END>')
        (& $ulArm -Name '125 replacement that costs more than the license itself (Tier 2, Savings 0: "the license itself")' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gMbx' -Tier 2 -Override @{ MailboxSizeMB = 46000 } -Base @('EXCHANGEDESKLESS') -Zero $true -Prev 'so no saving is put forward.' -Next '<END>')
        (& $ulArm -Name '125 removal already claimed on a guest with no dependency (Tier 2, Savings 0: "already covered")' -Def 'GUEST_REVIEW' -Tag 'GUEST_REVIEW' -Shape 'gNoMbx' -Tier 2 -Base @('SPE_E3') -Claim 'SPE_E3' -ClaimTag 'NEVER_SIGNED_IN' -ClaimSavings 476.04 -ClaimTier 1 -Zero $true -Prev 'before deciding.' -Next ' Note: mailbox coverage was not measured on this run')
        # -- the hold suffix: a CONFIRMED litigation hold appends a CAUTION callout to the removal cards, and the clause stands BEFORE it (owner
        #    decision 2026-10-12: ahead of any IMPORTANT / data-backup / hold suffix). The five cards below carry the suffix right behind the clause; the
#    two flat removals that CLAIM the licence carry it too, and are pinned in the Describe that follows. --
        (& $ulArm -Name '030 AUTOMATION_ACCOUNT, the non-interactive verdict, on a confirmed hold (Tier 1)' -Def 'NEVER_SIGNED_IN' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestNeverHold' -Tier 1 -Override $ulAuto -Prev '(no user license needed).' -Next $ulHold)
        (& $ulArm -Name '030 AUTOMATION_ACCOUNT, the service-account pattern, on a confirmed hold (Tier 1)' -Def 'NEVER_SIGNED_IN' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestNeverHold' -Tier 1 -Override @{ UPN = 'svc_app@contoso.com' } -Prev '(no user license needed).' -Next $ulHold)
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, the non-interactive verdict, on a confirmed hold (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormantHold' -Tier 1 -Override ($ulAuto + @{ ODTotal = 5; HasAnyActivity = $true }) -Prev 'is appropriate.' -Next $ulHold)
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, recent non-interactive sign-in, on a confirmed hold (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormantHold' -Tier 1 -Override @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09' } -Prev 'on this account.' -Next $ulHold)
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT, the service-account pattern, on a confirmed hold (Tier 1)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormantHold' -Tier 1 -Override @{ UPN = 'svc_app@contoso.com' } -Prev 'on this account.' -Next $ulHold)
    )
    # The cards that book nothing and quote no figure: the clause stays out of them, to the byte.
    $ulUnbookedArms = @(
        (& $ulArm -Name '030 ONBOARDING_WATCH (a 30-59-day-old account)' -Def 'NEVER_SIGNED_IN' -Tag 'ONBOARDING_WATCH' -Shape 'nonGuestNever' -Tier 2 -Override @{ DaysSinceAccountCreated = 45; AccountCreatedDate = '2026-08-28' } -Prev '' -Next '')
        (& $ulArm -Name '030 activity card (no sign-in on record, activity detected)' -Def 'NEVER_SIGNED_IN' -Tag 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Tier 2 -Override @{ ODTotal = 5; HasAnyActivity = $true } -Prev '' -Next '')
        (& $ulArm -Name '040 STALE_SIGNIN' -Def 'DORMANT' -Tag 'STALE_SIGNIN' -Shape 'nonGuestDormant' -Tier 2 -Override @{ UsesWeb = $true; HasAnyActivity = $true } -Prev '' -Next '')
        (& $ulArm -Name '040 AUTOMATION_ACCOUNT on an admin (Tier 2, Savings 0)' -Def 'DORMANT' -Tag 'AUTOMATION_ACCOUNT' -Shape 'nonGuestDormantAdmin' -Tier 2 -Override @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09' } -Prev '' -Next '')
        (& $ulArm -Name '040 base DORMANT on an admin (Tier 2, Savings 0)' -Def 'DORMANT' -Tag 'DORMANT' -Shape 'nonGuestDormantAdmin' -Tier 2 -Override @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09'; NiSignatureVerdict = 'UserDevice'; NiEvidence = ' Sign-ins come from an enrolled device.' } -Prev '' -Next '')
    )
    BeforeAll {
        # The card an arm reaches on a seat. A claim stub puts a prior booked claim on the seat (125's increment exists only beside one).
        function script:Get-UlArmCard {
            param([string]$Def, [string]$Tag, [string]$Shape, [hashtable]$Override, [string[]]$Skus, [string]$Claim = '',
                  [string]$ClaimTag = 'ZZ_CLAIM', [decimal]$ClaimSavings = 100, [int]$ClaimTier = 2)
            if ($Claim) {
                $recs = Get-UlChain -Defs @($Def) -Shape $Shape -Skus $Skus -Override $Override -Stubs @(New-UlClaim -Tag $ClaimTag -Sku $Claim -Savings $ClaimSavings -Tier $ClaimTier)
                return (Get-UlCard -Recs $recs -Tag $Tag -Def $Def -Shape $Shape -Skus $Skus)
            }
            return (Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Skus $Skus -Override $Override)
        }
        # The metadata a card carries that other scenarios read: its keys and its claim stamp.
        function script:Get-UlStamp {
            param($Card)
            $keys = if ($Card.Metadata) { (@($Card.Metadata.Keys) | Sort-Object) -join ',' } else { '' }
            $flagged = if ($Card.Metadata -and $Card.Metadata.ContainsKey('FlaggedSkus')) { (@($Card.Metadata['FlaggedSkus']) | Sort-Object) -join ',' } else { '' }
            return "keys=$keys;flagged=$flagged"
        }
        $script:ulE3Annual = "$($script:ulEur)$(([math]::Round([decimal](Get-SkuMonthlyPrice 'SPE_E3') * 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))"
        $script:ulNeedle = 'counts in spend and does not assess'
    }

    It '<Name>: the clause is on the card exactly once, in its place, and nothing else about the card moves' -ForEach $ulBookedArms {
        $ctlSkus = @($Base) + @($Extra)
        $dynSkus = $ctlSkus + $script:ulDyn
        $ctl = Get-UlArmCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus $ctlSkus -Claim $Claim -ClaimTag $ClaimTag -ClaimSavings $ClaimSavings -ClaimTier $ClaimTier
        $dyn = Get-UlArmCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus $dynSkus -Claim $Claim -ClaimTag $ClaimTag -ClaimSavings $ClaimSavings -ClaimTier $ClaimTier
        $clause = Get-UlClause -Skus $dynSkus
        $clause | Should -BeLike ' The account also holds 1 Dynamics 365 license (*) that this audit counts in spend and does not assess, so it is not in this figure.' -Because 'non-vacuity: the helper speaks for this seat'
        # the seat reached the card it is named for, on the tier it is named for
        $ctl.Tier | Should -Be $Tier -Because "non-vacuity: $Name reached its card"
        $dyn.Tier | Should -Be $Tier
        if ($Zero) {
            foreach ($card in @($ctl, $dyn)) {
                $card.Savings | Should -Be 0 -Because "$Name : the card books nothing (Tier 2 with Savings 0, never Tier 1)"
                $card.Confidence | Should -Be 'Review'
            }
        }
        # exactly once, and not at all on the seat without the licence
        ([regex]::Matches($dyn.Text, $script:ulNeedle)).Count | Should -Be 1 -Because 'the clause is on the card once, never twice and never missing'
        ([regex]::Matches($ctl.Text, $script:ulNeedle)).Count | Should -Be 0 -Because 'CONTROL: the seat without the licence has nothing to say'
        # nothing else about the card moves: the clause is the only difference, and every field other scenarios read is the control's
        $inText = if ($Lead) { $clause.TrimStart() + ' ' } else { $clause }
        $dyn.Text.Replace($inText, '') | Should -BeExactly $ctl.Text -Because 'removing the clause gives the card on the seat without the licence, to the byte'
        $dyn.Savings | Should -Be $ctl.Savings
        $dyn.ComplianceCost | Should -Be $ctl.ComplianceCost
        $dyn.Confidence | Should -Be $ctl.Confidence
        $dyn.Priority | Should -Be $ctl.Priority
        $dyn.Category | Should -Be $ctl.Category
        (Get-UlStamp $dyn) | Should -BeExactly (Get-UlStamp $ctl) -Because 'the claim stamp and the other metadata are the control''s: a licence the figure does not hold is not claimed'
        # where it stands
        $at = $dyn.Text.IndexOf($inText, [StringComparison]::Ordinal)
        $at | Should -BeGreaterThan 0
        $before = $dyn.Text.Substring(0, $at)
        $after = $dyn.Text.Substring($at + $inText.Length)
        $prevText = $Prev.Replace('{E3}', $script:ulE3Annual)
        $before.EndsWith($prevText, [StringComparison]::Ordinal) | Should -BeTrue -Because "the clause comes directly after '$prevText'; the text before it ends '$($before.Substring([Math]::Max(0, $before.Length - 70)))'"
        if ($Next -eq '<END>') {
            $after | Should -BeExactly '' -Because 'nothing follows the clause on this card'
        } else {
            $after.StartsWith($Next, [StringComparison]::Ordinal) | Should -BeTrue -Because "the clause is directly followed by '$Next'; the text after it starts '$($after.Substring(0, [Math]::Min(70, $after.Length)))'"
        }
        if ($Money) {
            $money = " Potential annual savings: $($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))."
            $dyn.Text.EndsWith($money, [StringComparison]::Ordinal) | Should -BeTrue -Because 'the money sentence is still the LAST sentence, which is what the dashboards lift into the euro badge'
            $dyn.Text.EndsWith("$inText$money", [StringComparison]::Ordinal) | Should -BeTrue -Because 'and the clause stands immediately before it'
        }
    }

    It '<Name>: the card books nothing and quotes no figure, so it is the same card with the licence beside it, to the byte' -ForEach $ulUnbookedArms {
        $ctl = Get-UlArmCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @($Base) -Claim $Claim
        $dyn = Get-UlArmCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus (@($Base) + $script:ulDyn) -Claim $Claim
        $ctl.Tier | Should -Be $Tier -Because "non-vacuity: $Name reached its card, at Tier 2"
        $ctl.Savings | Should -Be 0 -Because 'non-vacuity: it books nothing'
        $dyn.Text | Should -BeExactly $ctl.Text
        $dyn.Text | Should -Not -BeLike "*$($script:ulNeedle)*"
        $dyn.Savings | Should -Be 0
        $dyn.Tier | Should -Be $Tier
        (Get-UlStamp $dyn) | Should -BeExactly (Get-UlStamp $ctl)
        # CONTROL: the helper does speak for this seat -- the silence above is the card's, not the seat's.
        (Get-UlClause -Skus (@($Base) + $script:ulDyn)) | Should -Not -BeNullOrEmpty
    }

    It '<Name>: a Dynamics-only account has no Microsoft 365 cost of its own, books nothing at Tier 1, and the clause says it holds the licence and quotes no figure for it, once' -ForEach @(
        @{ Name = '030 AUTOMATION_ACCOUNT, the non-interactive verdict'; Def = 'NEVER_SIGNED_IN'; Tag = 'AUTOMATION_ACCOUNT'; Shape = 'nonGuestNever'; Override = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' Non-interactive sign-ins show steady traffic from one application.' } }
    ) {
        $card = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Skus @($script:ulDyn) -Override $Override
        $card.Tier | Should -Be 1
        $card.Savings | Should -Be 0 -Because 'no assessable cost: the Dynamics licence is in no figure'
        $clause = Get-UlClause -Skus @($script:ulDyn)
        $clause | Should -BeLike ' The account holds 1 Dynamics 365 license (*) that this audit counts in spend and does not assess, so no figure is quoted for it.' -Because 'non-vacuity: the account has no cost of its own, so "holds" and not "also holds"'
        ([regex]::Matches($card.Text, $script:ulNeedle)).Count | Should -Be 1
        $card.Text.Contains($clause) | Should -BeTrue
        $card.Text | Should -Not -BeLike '*not in this figure*' -Because 'the card has no figure'
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# The Dynamics 365 licence CLAIMED by the routes that rest on sign-in evidence alone (owner decision 2026-10-12, the second one of the day).
#
# A disabled account, an account that has never signed in and a dormant account are dead on every channel, so the Dynamics 365 licence they
# hold is as removable as their Microsoft 365 licence. Nine arms claim it (hold-blocked variants included -- the litigation hold is on the
# mailbox, not on the Dynamics licence): 010's DISABLED_ACCOUNT, DISABLED_ACCOUNT_REVIEW and INACTIVE_HOLD, 030's flat NEVER_SIGNED_IN
# (both legs), 040's base DORMANT on a non-admin and DORMANT_ADMIN. Each is pinned against its TWIN, the same seat without the licence:
#   * the figure is the twin's plus the licence's yearly price (1,092.00 for Dynamics 365 Sales Enterprise), and the row books it;
#   * the claim stamp is the twin's plus the licence -- ON TOP of the whole paid stack, never instead of it;
#   * Metadata.ClaimsUnassessedCost carries the amount, and the twin carries no marker;
#   * the claimed sentence is on the card exactly once, the not-assessed sentence never, and what stands around it is the twin's text;
#   * Tier, Confidence, Priority, Category and the compliance cost are the twin's, and a hold-blocked arm keeps its hold stamp.
# A Dynamics-only account books the licence alone. The automation cards, the shared-mailbox conversions, STALE_SIGNIN and the admin base card
# do NOT claim (the per-arm table above holds them byte for byte), and a card the PSTN hedge zeroes claims nothing.
# ---------------------------------------------------------------------------------------------------------------------------------------
Describe '010-DisabledAccount, 030-NeverSignedIn and 040-Dormant -- the routes that rest on sign-in evidence alone CLAIM the Dynamics 365 licence (owner decision 2026-10-12, the second one)' {
    $ccData = ' IMPORTANT: this account has data'
    $ccHold = ' CAUTION: this mailbox is on litigation hold'
    # One arm = one seat that reaches one claiming card. Prev / Next are the text directly before / after the claimed sentence ('<END>' = it ends the
    # text; for the hold card the sentence is the parenthetical inside the money sentence, so Next is the full stop that closes it). Quotes = the card
    # prints the figure it books (DORMANT_ADMIN in its spend sentence, INACTIVE_HOLD in its money sentence), so the twin's text is compared with
    # the claimed total put back to the twin's. DynOnly = a Dynamics-only seat reaches the same card. Held = a confirmed litigation hold stamps it.
    # Monthly = the card's first sentence quotes the MONTHLY amount of the figure it books (INACTIVE_HOLD's qualifying text, the second fix round), so the twin
    # comparison puts the twin's monthly amount back too.
    $ccArm = {
        param([string]$Name, [string]$Def, [string]$Tag, [string]$Shape, [string]$Prev, [string]$Next, [hashtable]$Override = @{},
              [bool]$Quotes = $false, [bool]$Inline = $false, [bool]$DynOnly = $true, [bool]$Held = $false, [string]$Reason = '', [bool]$Monthly = $false)
        @{ Name = $Name; Def = $Def; Tag = $Tag; Shape = $Shape; Prev = $Prev; Next = $Next; Override = $Override; Quotes = $Quotes; Inline = $Inline; DynOnly = $DynOnly; Held = $Held; Reason = $Reason; Monthly = $Monthly }
    }
    # The route's own evidence, as the scenarios write it into the claimed sentence (a source pin further down holds the literals in 010 / 030 / 040
    # equal to the ones the helper tests use).
    $ccReasonRecord = 'the account shows no sign-in on record'
    $ccReasonDormant = 'the account shows no recent interactive sign-in'
    $ccReasonDisabled = 'the account is disabled'
    $ccArms = @(
        (& $ccArm -Name '030 flat NEVER_SIGNED_IN' -Def 'NEVER_SIGNED_IN' -Tag 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Prev 'so treat this as ambiguous.' -Next $ccData -Reason $ccReasonRecord)
        (& $ccArm -Name '030 flat NEVER_SIGNED_IN on a confirmed hold' -Def 'NEVER_SIGNED_IN' -Tag 'NEVER_SIGNED_IN' -Shape 'nonGuestNeverHold' -Prev 'so treat this as ambiguous.' -Next $ccHold -Held $true -Reason $ccReasonRecord)
        (& $ccArm -Name '040 base DORMANT' -Def 'DORMANT' -Tag 'DORMANT' -Shape 'nonGuestDormant' -Prev 'on this account.' -Next $ccData -Reason $ccReasonDormant)
        (& $ccArm -Name '040 base DORMANT on a confirmed hold' -Def 'DORMANT' -Tag 'DORMANT' -Shape 'nonGuestDormantHold' -Prev 'on this account.' -Next $ccHold -Held $true -Reason $ccReasonDormant)
        (& $ccArm -Name '040 DORMANT_ADMIN (the spend sentence quotes the figure the card books)' -Def 'DORMANT' -Tag 'DORMANT_ADMIN' -Shape 'nonGuestDormantAdmin' -Quotes $true -Prev 'an opportunity to tighten access controls.' -Next ' Consider removing the admin role or reassigning the license.' -Reason $ccReasonDormant)
        (& $ccArm -Name '040 DORMANT_ADMIN on a confirmed hold' -Def 'DORMANT' -Tag 'DORMANT_ADMIN' -Shape 'nonGuestDormantAdminHold' -Quotes $true -Prev 'an opportunity to tighten access controls.' -Next ' Consider removing the admin role or reassigning the license.' -Held $true -Reason $ccReasonDormant)
        (& $ccArm -Name '010 DISABLED_ACCOUNT' -Def 'DISABLED_ACCOUNT' -Tag 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Prev 'Review whether the license can be removed to reduce costs.' -Next ' Last interactive sign-in:' -Reason $ccReasonDisabled)
        (& $ccArm -Name '010 DISABLED_ACCOUNT_REVIEW (the Exchange sweep missed the account; Review)' -Def 'DISABLED_ACCOUNT' -Tag 'DISABLED_ACCOUNT_REVIEW' -Shape 'disabledExoMissed' -DynOnly $false -Prev 'before removing the license to avoid data loss.' -Next $ccData -Reason $ccReasonDisabled)
        (& $ccArm -Name '010 INACTIVE_HOLD (hold-blocked; the sentence is the parenthetical inside the money sentence)' -Def 'DISABLED_ACCOUNT' -Tag 'INACTIVE_HOLD' -Shape 'disabledHold' -Quotes $true -Inline $true -Monthly $true -Prev '' -Next '.' -Reason $ccReasonDisabled)
    )
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:ccClaimNeedle = 'included in this figure because'
        $script:ccNotAssessedNeedle = 'counts in spend and does not assess'
        $script:ccE3 = [math]::Round([decimal](Get-SkuMonthlyPrice 'SPE_E3') * 12, 2)
        $script:ccDynYear = [math]::Round([decimal](Get-SkuMonthlyPrice $script:ulDyn) * 12, 2)
        # The row Build-UserRow writes for a seat, through the WHOLE scenario set (every other card on the seat is in the chain).
        function script:Get-CcRow {
            param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{})
            $seat = New-UlSeat -Shape $Shape -Skus $Skus -Override $Override
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:ulScenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape / $($Skus -join '+')" }
            return (Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs))
        }
        function script:Get-CcKeys { param($Card) if ($Card.Metadata) { (@($Card.Metadata.Keys) | Sort-Object) -join ',' } else { '' } }
    }

    It '<Name>: books the twin''s figure plus the licence''s yearly price, claims the licence on top of the whole paid stack, carries the marker, and keeps everything else the twin''s' -ForEach $ccArms {
        $ctl = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @('SPE_E3')
        $dyn = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @('SPE_E3', $script:ulDyn)
        $ctl.Tier | Should -Be 1 -Because "non-vacuity: $Name reached its Tier-1 card"
        $ctl.Savings | Should -Be $script:ccE3 -Because 'non-vacuity: the twin books the Microsoft 365 E3 cost'
        $dyn.Tier | Should -Be 1
        $dyn.Savings | Should -Be ($ctl.Savings + $script:ccDynYear) -Because 'the twin''s figure plus 91.00 x 12'
        @($ctl.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3') -Because 'non-vacuity: the twin claims the whole paid stack'
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDyn) -Because 'the licence is APPENDED to the whole paid stack: a stamp that named only the licence would release every consumer of the suite'
        $dyn.Metadata['ClaimsUnassessedCost'] | Should -Be $script:ccDynYear
        $ctl.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse -Because 'CONTROL: the seat without the licence claims nothing'
        (Get-CcKeys $dyn) | Should -BeExactly ((@($ctl.Metadata.Keys) + 'ClaimsUnassessedCost' | Sort-Object) -join ',') -Because 'the marker is the only key the claim adds (a hold stamp stays where the twin has it)'
        $dyn.Metadata.ContainsKey('HoldBlocked') | Should -Be $Held
        $ctl.Metadata.ContainsKey('HoldBlocked') | Should -Be $Held
        $dyn.Confidence | Should -Be $ctl.Confidence
        $dyn.Priority | Should -Be $ctl.Priority
        $dyn.Category | Should -Be $ctl.Category
        $dyn.ComplianceCost | Should -Be $ctl.ComplianceCost
        if ($Held) { $dyn.Confidence | Should -Be 'Review' -Because 'a hold-blocked card claims at the card''s own Review confidence' }
    }

    It '<Name>: says the licence is IN the figure exactly once, never that it is not, and stands where the not-assessed sentence stood with the rest of the card the twin''s' -ForEach $ccArms {
        $skus = @('SPE_E3', $script:ulDyn)
        $ctl = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @('SPE_E3')
        $dyn = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus $skus
        $claimed = Get-UlClause -Skus $skus -Claimed -Reason $Reason -Inline:$Inline
        $claimed | Should -BeLike "*, included in this figure because $Reason*" -Because 'non-vacuity: the helper speaks for this seat, with the route''s own evidence'
        ([regex]::Matches($dyn.Text, [regex]::Escape("included in this figure because $Reason"))).Count | Should -Be 1
        ([regex]::Matches($dyn.Text, [regex]::Escape($script:ccClaimNeedle))).Count | Should -Be 1 -Because 'and it is the ONLY claimed sentence on the card, whatever its reason'
        if ($Reason -eq $script:ulReasonRecord) {
            $dyn.Text | Should -BeLike '*included in this figure because the account shows no sign-in on record.*' -Because '030''s claim is record-based, by design: its own card calls a missing record ambiguous before April 2020 (the second fix round)'
        } else {
            $dyn.Text | Should -Not -BeLike '*no sign-in on record*' -Because 'no 040 or 010 card says a sign-in is missing from the record: a dormant account has one, and a disabled account may have signed in yesterday'
        }
        ([regex]::Matches($dyn.Text, $script:ccNotAssessedNeedle)).Count | Should -Be 0 -Because 'one sentence, never both: the card says the licence is in the figure'
        ([regex]::Matches($ctl.Text, [regex]::Escape($script:ccClaimNeedle))).Count | Should -Be 0 -Because 'CONTROL: the seat without the licence has nothing to say'
        $dyn.Text.Contains($claimed) | Should -BeTrue
        $rest = $dyn.Text.Replace($claimed, '')
        if ($Quotes) {
            # the card prints the figure it books: put the twin's figure back where the claimed total stands
            $rest = $rest.Replace("$($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))", "$($script:ulEur)$($ctl.Savings.ToString('N2', [cultureinfo]::InvariantCulture))")
        }
        if ($Monthly) {
            # the first sentence of the hold card quotes the monthly amount of the figure the card books: put the twin's monthly amount back
            $rest = $rest.Replace("($($script:ulEur)$(([math]::Round([decimal]$dyn.Savings / 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo)", "($($script:ulEur)$(([math]::Round([decimal]$ctl.Savings / 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
        }
        $rest | Should -BeExactly $ctl.Text -Because 'removing the sentence (and, on a card that quotes its figure, the claimed total) gives the card on the seat without the licence, to the byte'
        $at = $dyn.Text.IndexOf($claimed, [StringComparison]::Ordinal)
        $before = $dyn.Text.Substring(0, $at)
        $after = $dyn.Text.Substring($at + $claimed.Length)
        $before.EndsWith($Prev, [StringComparison]::Ordinal) | Should -BeTrue -Because "the claimed sentence comes directly after '$Prev'; the text before it ends '$($before.Substring([Math]::Max(0, $before.Length - 70)))'"
        if ($Next -eq '<END>') { $after | Should -BeExactly '' } else {
            $after.StartsWith($Next, [StringComparison]::Ordinal) | Should -BeTrue -Because "it is directly followed by '$Next'; the text after it starts '$($after.Substring(0, [Math]::Min(70, $after.Length)))'"
        }
        if ($Inline) {
            # the money sentence is the LAST sentence of the card and quotes the claimed figure right before the parenthetical
            $dyn.Text.EndsWith("$($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))$claimed.") | Should -BeTrue -Because 'the money sentence stays last, and the parenthetical stands inside it'
        }
    }

    It '<Name>: names its OWN route''s evidence and no other route''s, and only 030''s arms say a sign-in is missing from the record (the second fix round)' -ForEach $ccArms {
        $dyn = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @('SPE_E3', $script:ulDyn)
        $Reason | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the arm declares its route''s evidence'
        $dyn.Text.Contains("included in this figure because $Reason") | Should -BeTrue -Because "$Name : the claimed sentence ends with its route's own evidence ('$Reason')"
        foreach ($other in @($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled)) {
            if ($other -ne $Reason) { $dyn.Text.Contains("included in this figure because $other") | Should -BeFalse -Because "$Name : another route's evidence ('$other') stands on this card" }
        }
        if ($Reason -eq $script:ulReasonRecord) { $dyn.Text | Should -BeLike '*no sign-in on record*' -Because "$Name : 030's own evidence is the record" }
        else { $dyn.Text | Should -Not -BeLike '*no sign-in on record*' -Because "$Name : only 030's evidence is the record" }
    }

    It '<Name>: the row Build-UserRow writes books the card''s figure, reports the claimed part in column 108, and keeps the per-user cost column the assessable cost' -ForEach $ccArms {
        $row = Get-CcRow -Shape $Shape -Skus @('SPE_E3', $script:ulDyn) -Override $Override
        $twinRow = Get-CcRow -Shape $Shape -Skus @('SPE_E3') -Override $Override
        [decimal]$twinRow.'Estimated Annual Savings (EUR)' | Should -Be $script:ccE3 -Because 'non-vacuity: the twin row books the Microsoft 365 E3 cost'
        [decimal]$twinRow.'Unassessed Licence Claimed (EUR)' | Should -Be 0
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be ($script:ccE3 + $script:ccDynYear) -Because 'the cap moved by exactly the claimed amount'
        [decimal]$row.'Unassessed Licence Claimed (EUR)' | Should -Be $script:ccDynYear
        [decimal]$row.'Unassessed Licence Cost (EUR)' | Should -Be $script:ccDynYear -Because 'the licence is still counted in the spend'
        [decimal]$row.'Annual License Cost (EUR)' | Should -Be $script:ccE3 -Because 'the per-user cost column stays the ASSESSABLE cost'
    }

    It '<Name>: a Dynamics-only account books the licence alone: the figure is the licence''s price, the stamp is the licence, the sentence says the account "holds" it, and the row books it' -ForEach @($ccArms | Where-Object { $_.DynOnly }) {
        $dyn = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Override $Override -Skus @($script:ulDyn)
        $claimed = Get-UlClause -Skus @($script:ulDyn) -Claimed -Reason $Reason -Inline:$Inline
        $claimed | Should -BeLike '*the account holds 1 Dynamics 365 license*' -Because 'non-vacuity: no Microsoft 365 cost of its own, so "holds" and not "also holds"'
        $dyn.Tier | Should -Be 1
        $dyn.Savings | Should -Be $script:ccDynYear -Because 'an explicit figure: 0 + 91.00 x 12 (a Tier-1 Savings of 0 would be the AnnualCost fallback, which is 0 here)'
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @($script:ulDyn) -Because 'the paid stack is empty (a priced Dynamics licence is counted aside), so the stamp is the licence'
        $dyn.Metadata['ClaimsUnassessedCost'] | Should -Be $script:ccDynYear
        $dyn.Metadata.ContainsKey('HoldBlocked') | Should -Be $Held -Because 'the hold stamp follows the booked figure, which this account has only through the claim'
        $dyn.Text.Contains($claimed) | Should -BeTrue
        ([regex]::Matches($dyn.Text, $script:ccNotAssessedNeedle)).Count | Should -Be 0
        $dyn.Text | Should -Not -BeLike '*No financial impact*'
        $dyn.Text | Should -Not -BeLike '*free SKU only*'
        $row = Get-CcRow -Shape $Shape -Skus @($script:ulDyn) -Override $Override
        [decimal]$row.'Annual License Cost (EUR)' | Should -Be 0
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be $script:ccDynYear -Because 'the cap moved from 0 to the claimed amount'
        [decimal]$row.'Unassessed Licence Claimed (EUR)' | Should -Be $script:ccDynYear
    }

    It '<Name>: a card held over the telephone service (finding 32) does not claim -- no marker, no stamp, no figure, and it is the card of the seat without the licence' -ForEach @(
        @{ Name = '030 flat NEVER_SIGNED_IN'; Def = 'NEVER_SIGNED_IN'; Tag = 'NEVER_SIGNED_IN'; Shape = 'nonGuestNever' }
        @{ Name = '030 flat NEVER_SIGNED_IN on a confirmed hold'; Def = 'NEVER_SIGNED_IN'; Tag = 'NEVER_SIGNED_IN'; Shape = 'nonGuestNeverHold' }
        @{ Name = '040 base DORMANT'; Def = 'DORMANT'; Tag = 'DORMANT'; Shape = 'nonGuestDormant' }
        @{ Name = '040 DORMANT_ADMIN'; Def = 'DORMANT'; Tag = 'DORMANT_ADMIN'; Shape = 'nonGuestDormantAdmin' }
    ) {
        $skus = @('SPE_E3', 'MCOEV', $script:ulDyn)
        $card = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Skus $skus
        $card.Text | Should -BeLike '*Verify the telephone service of this account first.*' -Because 'non-vacuity: the card is held'
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2 -Because 'a zeroed Tier-1 rec would be re-inflated to the full AnnualCost by the row builder'
        $card.Confidence | Should -Be 'Review'
        $card.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $card.Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        $row = Get-CcRow -Shape $Shape -Skus $skus
        [decimal]$row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
        [decimal]$row.'Unassessed Licence Cost (EUR)' | Should -Be $script:ccDynYear -Because 'the licence is still counted in the spend'
        # A held card has no figure, so it says nothing of what the figure would leave out: it is the card of the seat without the licence, to the byte.
        ([regex]::Matches($card.Text, [regex]::Escape($script:ccClaimNeedle))).Count | Should -Be 0 -Because "$Name : a hedged card claims nothing, so it never says the licence is in its figure"
        $twin = Get-UlCard -Def $Def -Tag $Tag -Shape $Shape -Skus @('SPE_E3', 'MCOEV')
        $twin.Text | Should -BeLike '*Verify the telephone service of this account first.*' -Because 'non-vacuity: the twin is held too'
        $card.Text | Should -BeExactly $twin.Text -Because "$Name : the card of the seat without the licence"
    }

    It 'the automation cards, the conversions, STALE_SIGNIN and the admin base card never carry the claim marker, with the licence beside the suite or alone' -ForEach @(
        @{ Name = '030 AUTOMATION_ACCOUNT, the non-interactive verdict'; Def = 'NEVER_SIGNED_IN'; Tag = 'AUTOMATION_ACCOUNT'; Shape = 'nonGuestNever'; Override = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' Non-interactive sign-ins show steady traffic from one application.' } }
        @{ Name = '030 AUTOMATION_ACCOUNT, the service-account pattern'; Def = 'NEVER_SIGNED_IN'; Tag = 'AUTOMATION_ACCOUNT'; Shape = 'nonGuestNever'; Override = @{ UPN = 'svc_app@contoso.com' } }
        @{ Name = '030 SHARED_MBX_CANDIDATE'; Def = 'NEVER_SIGNED_IN'; Tag = 'SHARED_MBX_CANDIDATE'; Shape = 'nonGuestNever'; Override = @{ EmailReceive = 500; EmailTotal = 500; EmailSend = 0; MailboxSizeMB = 2000 } }
        @{ Name = '040 AUTOMATION_ACCOUNT, recent non-interactive sign-in'; Def = 'DORMANT'; Tag = 'AUTOMATION_ACCOUNT'; Shape = 'nonGuestDormant'; Override = @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09' } }
        @{ Name = '040 SHARED_MBX_CANDIDATE'; Def = 'DORMANT'; Tag = 'SHARED_MBX_CANDIDATE'; Shape = 'nonGuestDormantRecv'; Override = @{ EmailReceive = 500; EmailTotal = 500; EmailSend = 0; MailboxSizeMB = 2000 } }
        @{ Name = '040 STALE_SIGNIN'; Def = 'DORMANT'; Tag = 'STALE_SIGNIN'; Shape = 'nonGuestDormant'; Override = @{ UsesWeb = $true; HasAnyActivity = $true } }
        @{ Name = '010 DISABLED_SHARED_MAILBOX'; Def = 'DISABLED_ACCOUNT'; Tag = 'DISABLED_SHARED_MAILBOX'; Shape = 'disabledShared'; Override = @{} }
    ) {
        foreach ($skus in @(@('SPE_E3', $script:ulDyn), @($script:ulDyn))) {
            $recs = Get-UlRecs -Def $Def -Shape $Shape -Skus $skus -Override $Override
            $hit = @($recs | Where-Object { $_.Tag -eq $Tag })
            if ($hit.Count -eq 0) { continue }   # a Dynamics-only seat may not reach the card at all; the suite seat does (asserted below)
            foreach ($rec in $hit) { $rec.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse -Because "$Name : $($rec.Tag) on $($skus -join '+') must not claim the licence" }
        }
        @(Get-UlRecs -Def $Def -Shape $Shape -Skus @('SPE_E3', $script:ulDyn) -Override $Override | Where-Object { $_.Tag -eq $Tag }).Count | Should -BeGreaterThan 0 -Because "non-vacuity: $Name is reached"
    }

    It '125-GuestReview beside a REAL claim: the guest card is the one the twin without the licence gets, and the claimed Dynamics part number is in the prior set but in no price' {
        # gNever: a guest who never signed in. 030 claims the account (a Tier-1 whole-stack removal, the licence now part of its stamp), then 125 reads
        # the claim. 125 nets the licences a prior claimed THAT THE GUEST HOLDS, at their own price, and skips a licence that fails Test-SkuIsAssessable,
        # so the Dynamics part number takes nothing off a figure that never held it. (The figure is 0 on both seats -- the removal already covers the
        # stack -- so the part that discriminates is the stub-claim It in the 125 Describe above; this one proves the REAL chain feeds it the claim.)
        $skus = @('SPE_E3', $script:ulDyn)
        $recs = Get-UlChain -Defs @('NEVER_SIGNED_IN', 'GUEST_REVIEW') -Shape 'gNever' -Skus $skus
        $twin = Get-UlChain -Defs @('NEVER_SIGNED_IN', 'GUEST_REVIEW') -Shape 'gNever' -Skus @('SPE_E3')
        $claim = Get-UlCard -Recs $recs -Tag 'NEVER_SIGNED_IN' -Def 'NEVER_SIGNED_IN' -Shape 'gNever' -Skus $skus
        $claim.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeTrue -Because 'non-vacuity: the claim reached the guest card'
        $priors = @{}
        foreach ($rec in @($recs | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' })) { if (-not $priors.ContainsKey($rec.Tag)) { $priors[$rec.Tag] = [System.Collections.Generic.List[object]]::new() }; $priors[$rec.Tag].Add($rec) }
        $named = Get-PriorClaimedSkus -PriorResults $priors
        $named | Should -Contain $script:ulDyn -Because 'the claimed licence is in the prior set'
        $named | Should -Contain 'SPE_E3'
        $guest = Get-UlCard -Recs $recs -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape 'gNever' -Skus $skus
        $guestTwin = Get-UlCard -Recs $twin -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape 'gNever' -Skus @('SPE_E3')
        $guest.Savings | Should -Be $guestTwin.Savings
        $guest.Tier | Should -Be $guestTwin.Tier
        $guest.Confidence | Should -Be $guestTwin.Confidence
    }

    # THE SECOND FIX ROUND, C1. 030's claim sentence is record-based. Its own card (the sign-in qualifier) calls a missing record AMBIGUOUS on an account created before
    # April 2020 or with no creation date, so "because the account has never signed in" asserted what the same card said it could not confirm. The four branches of the
    # qualifier are the four arms; the card is built by the real Evaluate on the priced leg (a suite beside the licence) and the zero-cost leg (the licence alone).
    It '030 <Name>: the card says what the record can and cannot show, and its claim sentence says only that the account shows no sign-in on record -- never that it has never signed in' -ForEach @(
        @{ Name = 'no creation date (the qualifier calls the missing record ambiguous)'; Override = @{}; Says = 'so treat this as ambiguous.'; Ambiguous = $true }
        @{ Name = 'created 2019-01-01, before Entra recorded interactive sign-ins (ambiguous)'; Override = @{ AccountCreatedDate = '2019-01-01'; DaysSinceAccountCreated = 2100 }; Says = 'so the absence is genuinely ambiguous.'; Ambiguous = $true }
        @{ Name = 'created 2020-06-15, inside the first tracking year (definitive)'; Override = @{ AccountCreatedDate = '2020-06-15'; DaysSinceAccountCreated = 1200 }; Says = 'this account has genuinely never signed in.'; Ambiguous = $false }
        @{ Name = 'created 2021-06-01 (definitive)'; Override = @{ AccountCreatedDate = '2021-06-01'; DaysSinceAccountCreated = 1000 }; Says = 'this account has genuinely never signed in.'; Ambiguous = $false }
    ) {
        foreach ($skus in @(@('SPE_E3', $script:ulDyn), @($script:ulDyn))) {
            $label = "$Name on $($skus -join '+')"
            $card = Get-UlCard -Def 'NEVER_SIGNED_IN' -Shape 'nonGuestNever' -Override $Override -Skus $skus
            $claimed = Get-UlClause -Skus $skus -Claimed -Reason $script:ulReasonRecord
            $card.Text | Should -BeLike "*$Says*" -Because "$label : non-vacuity: the card reached the qualifier branch it is named for"
            $card.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeTrue -Because "$label : non-vacuity: the card claims the licence"
            $claimed | Should -BeLike '* included in this figure because the account shows no sign-in on record.' -Because "$label : non-vacuity: the sentence the helper builds from 030's evidence"
            $card.Text.Contains($claimed) | Should -BeTrue -Because "$label : the claim sentence is on the card, to the byte"
            ([regex]::Matches($card.Text, 'included in this figure because')).Count | Should -Be 1 -Because "$label : and it is the only claimed sentence"
            $card.Text | Should -Not -BeLike '*because the account has never signed in*' -Because "$label : the claim never asserts what the card's own qualifier may call ambiguous"
            if ($Ambiguous) {
                $card.Text | Should -Not -BeLike '*never signed in*' -Because "$label : the record is ambiguous here, so nothing on the card (the qualifier, the claim) says the account has never signed in"
                $card.Text | Should -BeLike '*ambiguous*' -Because "$label : and the ambiguity sentence and the record-based reason stand on the SAME card"
            }
        }
    }

    # THE SECOND FIX ROUND, C2. INACTIVE_HOLD's qualifying text quotes "retains a paid license (EUR x/mo)" in its first sentence and the annual figure in its money
    # sentence. A card that claims books the Microsoft 365 cost plus the licence's yearly price, so the monthly amount is that figure over 12; the account's own
    # monthly cost beside the bigger total was the defect. The four qualifying legs are the four arms; the independent arithmetic is the price list.
    It '010 INACTIVE_HOLD <Name>: a card that claims quotes its annual figure over 12 as the monthly amount, to the cent, and the twin without the licence quotes the account''s own monthly cost' -ForEach @(
        @{ Name = 'Microsoft 365 E3 (the Enterprise leg)'; Base = 'SPE_E3' }
        @{ Name = 'Exchange Online Plan 2'; Base = 'EXCHANGEENTERPRISE' }
        @{ Name = 'Exchange Online Plan 1 with the Archiving add-on'; Base = 'EXCHANGESTANDARD,EXCHANGEARCHIVE_ADDON' }
        @{ Name = 'Business Premium'; Base = 'SPB' }
    ) {
        $base = @($Base -split ',')
        $ctl = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus $base -Tag 'INACTIVE_HOLD'
        $dyn = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus (@($base) + $script:ulDyn) -Tag 'INACTIVE_HOLD'
        $ownMonthly = [decimal]0
        foreach ($s in $base) { $ownMonthly += [decimal](Get-SkuMonthlyPrice $s) }
        $dynMonthly = $ownMonthly + [decimal](Get-SkuMonthlyPrice $script:ulDyn)
        $quote = { param([decimal]$Amount) "*retains a paid license ($($script:ulEur)$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))/mo)*" }
        $ctl.Text | Should -BeLike (& $quote $ownMonthly) -Because 'non-vacuity: the twin quotes the account''s own monthly cost'
        $ctl.Savings | Should -Be ($ownMonthly * 12) -Because 'non-vacuity: and its annual figure is that cost x 12'
        $dyn.Savings | Should -Be ($dynMonthly * 12) -Because 'the claiming card books the Microsoft 365 cost plus the licence''s yearly price'
        $dyn.Text | Should -BeLike (& $quote $dynMonthly) -Because 'its monthly amount is the figure it books over 12, to the cent'
        $dyn.Text | Should -Not -BeLike (& $quote $ownMonthly) -Because 'the Microsoft 365 cost alone beside a total that holds more is the defect'
        $dyn.Text | Should -BeLike "*Annual savings if conversion proceeds: $($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture)) (*" -Because 'and the annual figure in the money sentence is the one the monthly follows'
        [math]::Round([decimal]$dyn.Savings / 12, 2) | Should -Be $dynMonthly -Because 'monthly x 12 and annual / 12 agree to the cent'
    }

    It '010 INACTIVE_HOLD: a Dynamics licence with no price is not claimed, so the card keeps the account''s own monthly amount; a Dynamics-only account takes the text without a hold entitlement, which quotes no monthly amount and never "0.00/mo" beside the claimed annual figure' {
        $own = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus @('SPE_E3') -Tag 'INACTIVE_HOLD'
        $unpriced = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus @('SPE_E3', $script:ulDynUnpriced) -Tag 'INACTIVE_HOLD'
        $unpriced.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeFalse -Because 'non-vacuity: a licence with no price row is not claimed'
        $own.Text | Should -BeLike "*retains a paid license ($($script:ulEur)$(([decimal](Get-SkuMonthlyPrice 'SPE_E3')).ToString('N2', [cultureinfo]::InvariantCulture))/mo)*" -Because 'non-vacuity: the twin''s monthly amount'
        $unpriced.Text | Should -BeLike "*retains a paid license ($($script:ulEur)$(([decimal](Get-SkuMonthlyPrice 'SPE_E3')).ToString('N2', [cultureinfo]::InvariantCulture))/mo)*" -Because 'nothing claimed, so the monthly amount is the account''s own, as it always was'
        $dynOnly = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus @($script:ulDyn) -Tag 'INACTIVE_HOLD'
        $dynOnly.Metadata['ClaimsUnassessedCost'] | Should -Be $script:ccDynYear -Because 'non-vacuity: the Dynamics-only hold card claims the licence'
        $dynOnly.Text | Should -BeLike '*No held subscription that includes Litigation Hold*' -Because 'non-vacuity: no hold-capable licence, so it takes the text that quotes no monthly amount'
        $dynOnly.Text | Should -Not -Match '(?<![0-9.,])0[.,]00/mo' -Because 'a monthly amount of nothing beside the claimed annual figure is the defect'
        $dynOnly.Text | Should -Not -Match '/mo\)'
        $dynOnly.Text | Should -BeLike "*Annual savings once a reclaim path is established: $($script:ulEur)$($script:ccDynYear.ToString('N2', [cultureinfo]::InvariantCulture)) (*"
    }
}

Describe '010-DisabledAccount -- a disabled account whose licence is one the audit counts aside' {
    It 'a disabled account holding ONLY a priced Dynamics licence is a paid account: no "free SKU only. No financial waste", and it claims the licence (owner decision 2026-10-12, the second one)' {
        $card = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @($script:ulDyn)
        $clause = Get-UlClause -Skus @($script:ulDyn) -Claimed -Reason $script:ulReasonDisabled
        $card.Savings | Should -Be 1092.00
        $card.Text | Should -Not -BeLike '*free SKU only*'
        $card.Text | Should -Not -BeLike '*No financial waste*'
        $card.Text | Should -BeLike 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed to reduce costs.*'
        $card.Text.Contains($clause) | Should -BeTrue
    }
    It 'CONTROL: a disabled account with only a free licence still reads the free card' {
        $card = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @('FLOW_FREE')
        $card.Text | Should -BeExactly 'Account sign-in is blocked with free SKU only. No financial waste but consider reviewing this account for hygiene.'
    }
    It 'CONTROL: only an UNPRICED Dynamics licence keeps the unpriced-licence clause and gets no unassessed one' {
        $card = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @($script:ulDynUnpriced)
        $card.Text | Should -BeLike '*No list price is on file for*'
        $card.Text | Should -Not -BeLike '*counts in spend*'
    }
    It 'a suite beside the Dynamics licence books the suite AND the licence it claims, and carries the claimed sentence, with the "also"' {
        $ctl = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @('SPE_E3')
        $dyn = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledPlain' -Skus @('SPE_E3', $script:ulDyn)
        $ctl.Savings | Should -Be 476.04d -Because 'non-vacuity'
        $dyn.Savings | Should -Be 1568.04d -Because '476.04 + 91.00 x 12'
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @('SPE_E3', $script:ulDyn)
        $clause = Get-UlClause -Skus @('SPE_E3', $script:ulDyn) -Claimed -Reason $script:ulReasonDisabled
        $clause | Should -BeLike ' The account also holds*'
        $dyn.Text.Contains($clause) | Should -BeTrue -Because 'non-vacuity: the clause is on the card (removing an absent clause changes nothing)'
        $dyn.Text.Replace($clause, '') | Should -BeExactly $ctl.Text
    }
    It 'a disabled SHARED MAILBOX holding only the Dynamics licence reaches the shared-mailbox card (not the free one), and a suite beside it books the suite alone' {
        $only = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledShared' -Skus @($script:ulDyn) -Tag 'DISABLED_SHARED_MAILBOX'
        $only.Tag | Should -Be 'DISABLED_SHARED_MAILBOX'
        $only.Savings | Should -Be 0
        $only.Text.Contains((Get-UlClause -Skus @($script:ulDyn))) | Should -BeTrue
        $ctl = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledShared' -Skus @('SPE_E3') -Tag 'DISABLED_SHARED_MAILBOX'
        $dyn = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledShared' -Skus @('SPE_E3', $script:ulDyn) -Tag 'DISABLED_SHARED_MAILBOX'
        $dyn.Savings | Should -Be $ctl.Savings
        $dyn.Text.Contains((Get-UlClause -Skus @('SPE_E3', $script:ulDyn))) | Should -BeTrue -Because 'non-vacuity: the clause is on the card'
        $dyn.Text.Replace((Get-UlClause -Skus @('SPE_E3', $script:ulDyn)), '') | Should -BeExactly $ctl.Text
    }
    It 'the hold card, which has no sentence to spare, says it INSIDE its money sentence, after the figure it now claims into and before the full stop' {
        $ctl = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus @('SPE_E3') -Tag 'INACTIVE_HOLD'
        $dyn = Get-UlCard -Def 'DISABLED_ACCOUNT' -Shape 'disabledHold' -Skus @('SPE_E3', $script:ulDyn) -Tag 'INACTIVE_HOLD'
        $inline = Get-UlClause -Skus @('SPE_E3', $script:ulDyn) -Claimed -Inline -Reason $script:ulReasonDisabled
        $inline | Should -BeLike " (the account also holds*, included in this figure because $($script:ulReasonDisabled))"
        $dyn.Savings | Should -Be ($ctl.Savings + 1092.00) -Because 'the licence is claimed into the hold card''s figure'
        $dyn.Text.EndsWith("$($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))$inline.") | Should -BeTrue -Because 'the money sentence quotes the claimed figure, then the parenthetical, then its full stop'
        $restored = $dyn.Text.Replace($inline, '').Replace("$($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))", "$($script:ulEur)$($ctl.Savings.ToString('N2', [cultureinfo]::InvariantCulture))")
        # the first sentence quotes the monthly amount of the figure the card books (the second fix round): put the twin's monthly amount back too
        $restored.Replace("($($script:ulEur)$(([math]::Round([decimal]$dyn.Savings / 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo)", "($($script:ulEur)$(([math]::Round([decimal]$ctl.Savings / 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo)") | Should -BeExactly $ctl.Text
    }
}

Describe '091-TeamsStandaloneShelfware and 275-StandaloneExoShelfware -- "another paid licence is held" means one the figure holds' {
    It '091: a Dynamics licence beside the standalone Teams licence is no second paid SKU: the card stays Tier 1, and the clause stands before the money sentence' {
        $skus = @('Microsoft_Teams_Enterprise_New')
        $ctl = Get-UlCard -Def 'TEAMS_STANDALONE_SHELFWARE' -Shape 'nonGuestNoAct' -Skus $skus
        $dyn = Get-UlCard -Def 'TEAMS_STANDALONE_SHELFWARE' -Shape 'nonGuestNoAct' -Skus ($skus + $script:ulDyn)
        $ctl.Tier | Should -Be 1 -Because 'non-vacuity: the sole paid licence is a Tier-1 reclaim'
        $dyn.Tier | Should -Be 1
        $dyn.Savings | Should -Be $ctl.Savings
        $dyn.Text | Should -Not -BeLike '*other paid licenses*'
        $clause = Get-UlClause -Skus ($skus + $script:ulDyn)
        $dyn.Text.Contains($clause) | Should -BeTrue -Because 'non-vacuity: the clause is on the card (removing an absent clause changes nothing)'
        $dyn.Text.Replace($clause, '') | Should -BeExactly $ctl.Text
        $dyn.Text.EndsWith(" Annual savings: $($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture)).") | Should -BeTrue
    }
    It '091 CONTROL: an ordinary paid licence beside it makes the card Tier 2 and is named' {
        $pbi = Get-UlCard -Def 'TEAMS_STANDALONE_SHELFWARE' -Shape 'nonGuestNoAct' -Skus @('Microsoft_Teams_Enterprise_New', 'POWER_BI_PRO')
        $pbi.Tier | Should -Be 2
        $pbi.Text | Should -BeLike "*the account's other paid licenses (Power BI Pro) are not included in this figure*"
    }
    It '275: a Dynamics licence beside the standalone Exchange licence is no second paid SKU: Tier 1, and the clause stands before the money sentence' {
        $ctl = Get-UlCard -Def 'EXO_SHELFWARE' -Shape 'exMeasuredQuiet' -Skus @('EXCHANGESTANDARD')
        $dyn = Get-UlCard -Def 'EXO_SHELFWARE' -Shape 'exMeasuredQuiet' -Skus @('EXCHANGESTANDARD', $script:ulDyn)
        $ctl.Tier | Should -Be 1 -Because 'non-vacuity'
        $dyn.Tier | Should -Be 1
        $dyn.Savings | Should -Be $ctl.Savings
        $dyn.Text | Should -Not -BeLike '*other paid licenses*'
        $clause = Get-UlClause -Skus @('EXCHANGESTANDARD', $script:ulDyn)
        $dyn.Text.Contains($clause) | Should -BeTrue -Because 'non-vacuity: the clause is on the card (removing an absent clause changes nothing)'
        $dyn.Text.Replace($clause, '') | Should -BeExactly $ctl.Text
        $dyn.Text.EndsWith(" Potential annual savings: $($script:ulEur)$($dyn.Savings.ToString('N2', [cultureinfo]::InvariantCulture))") | Should -BeTrue
    }
    It '275 CONTROL: an ordinary paid licence beside it makes the card Tier 2 and is named' {
        $pbi = Get-UlCard -Def 'EXO_SHELFWARE' -Shape 'exMeasuredQuiet' -Skus @('EXCHANGESTANDARD', 'POWER_BI_PRO')
        $pbi.Tier | Should -Be 2
        $pbi.Text | Should -BeLike "*the account's other paid licenses (Power BI Pro) are not included in this figure*"
    }
}

Describe '100-CopilotAdoption -- the COPILOT residual is a pattern over every held part number' {
    It 'a Dynamics 365 part number that contains the word is no Microsoft 365 Copilot licence: the seat gets no Copilot card' {
        $recs = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'DYN365_COPILOT_FAKE')
        @($recs).Count | Should -Be 0
    }
    It 'CONTROL: a part number that is not a Dynamics one and contains the word reaches the same scenario and gets its card' {
        $recs = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'ZZ_COPILOT_FAKE')
        @($recs).Count | Should -Be 1 -Because 'non-vacuity: without the guard the Dynamics-named twin would reach this card too'
        $recs[0].Tag | Should -Be 'COPILOT_RECLAIM'
    }
    It 'beside a Security Copilot licence (which opens the scenario for another reason) the Dynamics-named part number is still no Copilot pick' {
        $dyn = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'MICROSOFT_SECURITY_COPILOT', 'DYN365_COPILOT_FAKE')
        @($dyn | ForEach-Object { $_.Tag }) | Should -Be @('COPILOT_SECURITY')
        $control = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'MICROSOFT_SECURITY_COPILOT', 'ZZ_COPILOT_FAKE')
        @($control | ForEach-Object { $_.Tag }) | Should -Contain 'COPILOT_RECLAIM' -Because 'CONTROL: the same seat with a part number that is not a Dynamics one picks it'
    }
    It 'the residual PICK prices what it picks: a PRICED Dynamics-named part number beside a real residual licence is neither priced nor named by the card' {
        # The pick prefers a priced candidate, so a Dynamics-named part number with a price would win it over an unpriced real one if the pick
        # list did not carry Test-SkuIsAssessable. The catalogue holds no such part number today, so the price row is synthetic and removed again.
        $fake = 'DYN365_COPILOT_PRICED_FAKE'
        $script:ulSku.MonthlyPrices[$fake] = [decimal]91.00
        try {
            (Get-SkuMonthlyPrice $fake) | Should -Be 91.00 -Because 'non-vacuity: the synthetic row is the price the pick would read'
            (Test-SkuIsAssessable -Sku $fake -SkuData $script:ulSku) | Should -BeFalse -Because 'non-vacuity: a Dynamics 365 part number by name, priced or not'
            $ctl = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'ZZ_COPILOT_FAKE')
            $dyn = Get-UlRecs -Def 'COPILOT' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', 'ZZ_COPILOT_FAKE', $fake)
        } finally {
            [void]$script:ulSku.MonthlyPrices.Remove($fake)
        }
        @($ctl).Count | Should -Be 1 -Because 'non-vacuity: the control seat reaches the residual card'
        @($dyn).Count | Should -Be 1
        $dyn[0].Savings | Should -Be $ctl[0].Savings -Because 'the 91.00 a month is in no figure'
        $dyn[0].Text | Should -BeExactly $ctl[0].Text -Because 'the card is the control, to the byte'
        $dyn[0].Text | Should -Not -BeLike "*$fake*"
    }
}

Describe 'Cards that name a held Dynamics licence without pricing it -- judged out of the class, and pinned so that stays true' {
    It '085: the E5 consolidation card keeps its figure beside a Dynamics licence and says the licence REMAINS as a separate cost (it is not in the figure)' {
        $skus = @('SPE_E3', 'POWER_BI_PRO')
        $ctl = Get-UlCard -Def 'SUITE_INVERSION' -Shape 'gMbx' -Skus $skus -Tag 'E5_CONSOLIDATION'
        $dyn = Get-UlCard -Def 'SUITE_INVERSION' -Shape 'gMbx' -Skus ($skus + $script:ulDyn) -Tag 'E5_CONSOLIDATION'
        $dyn.Savings | Should -Be $ctl.Savings
        $dyn.Text | Should -BeLike "* Not absorbed by * and remaining as separate cost: $($script:ulDynName).*"
        $ctl.Text | Should -Not -BeLike '*remaining as separate cost*'
        $dyn.Text | Should -Not -BeLike "*$((Get-SkuMonthlyPrice $script:ulDyn).ToString('N2', [cultureinfo]::InvariantCulture))*" -Because 'the price is in no sentence of the card'
    }
    It '185: the bundle card keeps its figure and names the co-held Dynamics licence as separate cost on top of the bundle' {
        $skus = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB')
        $ctl = Get-UlCard -Def 'BUNDLE' -Shape 'nonGuestActive' -Skus $skus
        $dyn = Get-UlCard -Def 'BUNDLE' -Shape 'nonGuestActive' -Skus ($skus + $script:ulDyn)
        $dyn.Savings | Should -Be $ctl.Savings
        @($dyn.Metadata['FlaggedSkus']) | Should -Be @($ctl.Metadata['FlaggedSkus'])
        $dyn.Text | Should -BeLike "*co-held $($script:ulDynName) remains separate cost on top of the bundle*"
        $dyn.Text | Should -Not -BeLike "*$((Get-SkuMonthlyPrice $script:ulDyn).ToString('N2', [cultureinfo]::InvariantCulture))*"
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# 3. The source pin. Every loop or pipeline in scenarios/ that hands the element it iterates to Get-SkuMonthlyPrice must carry
#    Test-SkuIsAssessable -- or be named below with the reason its list cannot hold a licence the audit counts aside. The allow-list is
#    compared to the unguarded sites EXACTLY: a new unguarded loop fails, and so does an entry that no longer matches one. The reasons
#    are classes, and each class is verified against the data in the tests after it, so an entry is a claim the suite re-checks.
# ---------------------------------------------------------------------------------------------------------------------------------------

Describe 'Source pin -- a loop over a held licence list that reads a price skips a licence the audit counts aside' {
    BeforeAll {
        $script:pinSites = Get-UlPriceSites -Folder (Join-Path $script:ulRoot 'scenarios')
        # key = file | the list the loop iterates (its head, whitespace collapsed); value = the reason CLASS, then the site-specific words.
        #   LITERAL   the list is filtered by membership in a set written out in the same scenario (or built from such literals)
        #   CATALOGUE the list is filtered by membership in a set the catalogue (SkuData) holds
        #   COVERAGE  070's claims: a held licence is priced after the suite that COVERS it is found, through the coverage tokens
        #   MAILBOX   010 only: the list is the held licences for which Test-SkuGrantsMailbox is true, or that license the archive
        #   SURVIVORS the price is only the paid-or-free FILTER of a list the card words as "remains as a separate cost" -- no sum, no figure
        $script:pinAllow = [ordered]@{
            '010-DisabledAccount.ps1|$arcCompareSkus010'      = 'MAILBOX: held licences that license the archive or host a mailbox; Test-SkuGrantsMailbox is false for every Dynamics or tenant-level part number'
            '025-NonHumanPremium.ps1|$matchedPremium'         = 'CATALOGUE: the held premium suites (Test-IsPremiumSuite over the catalogue''s premium-suite set)'
            '026-NonHumanAddon.ps1|$ctx.SkuList'              = 'LITERAL: the loop skips everything outside $interactiveAddOns (literal Visio, Project and Power BI part numbers beside the catalogue''s Copilot lists)'
            '070-DuplicateDetection.ps1|@($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) })' = 'CATALOGUE: the held licences that have a suiteIncludes row'
            '070-DuplicateDetection.ps1|$removalCandidates'   = 'COVERAGE: priced only to skip an unpriced licence; a licence is flagged a duplicate only when a suite covers it'
            '070-DuplicateDetection.ps1|$alreadyFlagged'      = 'COVERAGE: the licences a suite covers'
            '080-FrontlinePipeline.ps1|$keptHere080'          = 'COVERAGE: licences 070 claimed because a suite covers them; priced for what 070 no longer books, as its own $alreadyFlagged is'
            '085-SuiteInversion.ps1|$matchedAddons'           = 'CATALOGUE: the held E5 add-ons'
            '085-SuiteInversion.ps1|$absorbedAddons'          = 'CATALOGUE: the held E5 add-ons the target absorbs'
            '085-SuiteInversion.ps1|$ctx.SkuList'             = 'SURVIVORS: names the licences "remaining as separate cost" beside the E5; the price only decides paid-or-free'
            '095-Shelfware.ps1|$ctx.SkuList'                  = 'CATALOGUE: the loop skips everything outside SkuData.ExpensiveStandalone'
            '100-CopilotAdoption.ps1|$_cpCandidates'          = 'CATALOGUE: the Copilot lists from the catalogue, or the residual pattern, which carries Test-SkuIsAssessable'
            '100-CopilotAdoption.ps1|$_tpCandidates'         = 'CATALOGUE: the Teams Premium set'
            '105-TeamsPhone.ps1|$userCallingPlanSkus'         = 'CATALOGUE: the held calling plans (SkuData.CallingPlanSkus)'
            '140-SecurityGap.ps1|$userAddOns'                 = 'LITERAL: the held Defender add-ons ($atomicDefenderAddOns)'
            '160-RoomEquipment.ps1|$roomBaseCandidates'       = 'LITERAL: the held Microsoft 365 F1 / F3 spellings'
            '185-BundleConsolidation.ps1|$SkuList'            = 'SURVIVORS: names the licences "remaining as separate cost on top of the bundle"; the price only decides paid-or-free'
            '185-BundleConsolidation.ps1|$claimedStack185'    = 'LITERAL: the three licences the bundle arithmetic is built from'
            '185-BundleConsolidation.ps1|$e3Candidates185'    = 'LITERAL: the held Office 365 E3 spellings'
            '185-BundleConsolidation.ps1|$e5Candidates'       = 'LITERAL: the held Office 365 E5 spellings'
            '185-BundleConsolidation.ps1|$ctx.SkuList'        = 'LITERAL: the held Windows E3 / E5 spellings ($winE3Skus, $winE5Skus)'
            '190-Arbitrage.ps1|$e1Unclaimed190'               = 'LITERAL: the held Office 365 E1 spellings'
            '190-Arbitrage.ps1|$e3Candidates190'              = 'CATALOGUE: the held spellings that alias to Microsoft 365 E3'
            '195-FrankensteinSuite.ps1|$coveredBizAddons'     = 'LITERAL: the held Business security add-ons ($bizSecAddons)'
            '195-FrankensteinSuite.ps1|$uncoveredBizAddons'   = 'LITERAL: the held Business security add-ons ($bizSecAddons)'
            '195-FrankensteinSuite.ps1|$bizBasicHeld'         = 'LITERAL: the held Business Basic spellings'
            '215-WindowsLicenseWaste.ps1|$ctx.SkuList'        = 'LITERAL: the held standalone Windows licences (Helpers'' Get-WindowsStandaloneSkus, a literal list)'
            '226-IntuneDeviceStale.ps1|@($ctx.SkuList | Where-Object { $_ -in $endpointDefenderSkus })' = 'LITERAL: the held endpoint Defender licences'
            '230-DefenderOverlap.ps1|$ctx.SkuList'            = 'LITERAL: the loop skips everything outside the Defender add-on capability map'
            '256-ExoOnlyDowngrade.ps1|$suiteCandidates'       = 'LITERAL: the held E5 spellings and the Exchange-only suites (literal lists beside SkuData.E3Suites)'
            '271-NeverActivated.ps1|$naMatchedAppsSkus'       = 'LITERAL: the held Microsoft 365 Apps spellings'
            '285-PurviewUnderutilized.ps1|$_e5Candidates'     = 'LITERAL: the held E5 spellings that have an E3 twin'
        }
        $script:pinKey = { param($s) "$($s.File)|$($s.Source)" }
    }
    It 'finds the sites: the scan is not empty, and the files this class rule touched are among its guarded sites' {
        $script:pinSites.Count | Should -BeGreaterThan 60
        $guarded = @($script:pinSites | Where-Object { $_.Guarded })
        $guarded.Count | Should -BeGreaterThan 18
        foreach ($file in @('025-NonHumanPremium.ps1', '050-NoActivity.ps1', '125-GuestReview.ps1', '130-LegacyServiceAccount.ps1', '150-CloudPcUtilization.ps1', '160-RoomEquipment.ps1', '195-FrankensteinSuite.ps1', '091-TeamsStandaloneShelfware.ps1', '275-StandaloneExoShelfware.ps1')) {
            @($guarded | Where-Object { $_.File -eq $file }).Count | Should -BeGreaterThan 0 -Because "$file reads the price of a held licence list and guards it"
        }
        @($guarded | Where-Object { $_.File -eq '160-RoomEquipment.ps1' }).Count | Should -BeGreaterOrEqual 4 -Because '160 has four held-list price loops (two sums, two claim stamps)'
    }
    It 'every unguarded site is in the allow-list, and every allow-list entry still matches an unguarded site' {
        $unguarded = @($script:pinSites | Where-Object { -not $_.Guarded })
        $observed = @($unguarded | ForEach-Object { & $script:pinKey $_ } | Sort-Object -Unique)
        $allowed = @($script:pinAllow.Keys | Sort-Object)
        $unlisted = @($observed | Where-Object { $_ -notin $allowed })
        $stale = @($allowed | Where-Object { $_ -notin $observed })
        $unlisted | Should -BeNullOrEmpty -Because "a loop over a held licence list reads Get-SkuMonthlyPrice without Test-SkuIsAssessable: guard it, or allow-list it with its reason. Unlisted: $($unlisted -join ' ;; ')"
        $stale | Should -BeNullOrEmpty -Because "the allow-list names a loop that is guarded now, or gone: remove the entry. Stale: $($stale -join ' ;; ')"
        $observed.Count | Should -BeGreaterThan 25 -Because 'non-vacuity: the allow-list is checked against a real set'
    }
    It 'every allow-list entry names a reason class' {
        foreach ($key in $script:pinAllow.Keys) {
            $script:pinAllow[$key] | Should -Match '^(LITERAL|CATALOGUE|COVERAGE|MAILBOX|SURVIVORS): ' -Because $key
        }
    }
    It 'the scanner can fail: an unguarded loop, an unguarded pipeline and a variable with one unguarded assignment are flagged; guarded forms and a named licence are not' {
        $dir = Join-Path $TestDrive 'pin-scanner'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $unguarded = @'
@{
    Tag = 'ZZ_UNGUARDED'
    Evaluate = {
        param($ctx, $priorResults, $tenant)
        [decimal]$sum = 0
        foreach ($s in $ctx.SkuList) { $sum += Get-SkuMonthlyPrice $s }
        $priced = @($ctx.SkuList | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
        $list = @($ctx.SkuList | Where-Object { Test-SkuIsAssessable -Sku $_ })
        $list = @($ctx.SkuList)
        foreach ($t in $list) { $sum += Get-SkuMonthlyPrice $t }
        $named = Get-SkuMonthlyPrice 'SPE_E3'
        return $null
    }
}
'@
        $guardedText = @'
@{
    Tag = 'ZZ_GUARDED'
    Evaluate = {
        param($ctx, $priorResults, $tenant)
        [decimal]$sum = 0
        foreach ($s in $ctx.SkuList) { if (-not (Test-SkuIsAssessable -Sku $s)) { continue }; $sum += Get-SkuMonthlyPrice $s }
        $priced = @($ctx.SkuList | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
        $ordered = @($ctx.SkuList | Where-Object { Test-SkuIsAssessable -Sku $_ } | Sort-Object { [decimal](Get-SkuMonthlyPrice $_) })
        $list = @($ctx.SkuList | Where-Object { Test-SkuIsAssessable -Sku $_ })
        $deeper = @($list | Where-Object { $_ -ne 'X' })
        foreach ($t in $deeper) { $sum += Get-SkuMonthlyPrice $t }
        return $null
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $dir '901-unguarded.ps1'), $unguarded)
        [System.IO.File]::WriteAllText((Join-Path $dir '902-guarded.ps1'), $guardedText)
        $sites = Get-UlPriceSites -Folder $dir
        $bad = @($sites | Where-Object { $_.File -eq '901-unguarded.ps1' })
        $good = @($sites | Where-Object { $_.File -eq '902-guarded.ps1' })
        $bad.Count | Should -Be 3 -Because 'the loop, the pipeline and the loop over the half-guarded variable; the named SPE_E3 is no site'
        @($bad | Where-Object { $_.Guarded }).Count | Should -Be 0
        $good.Count | Should -Be 4
        @($good | Where-Object { -not $_.Guarded }).Count | Should -Be 0 -Because 'in the loop body, in the Where-Object, in an EARLIER stage of the pipeline, and through a variable derived from a guarded one'
    }
    It 'the reasons hold (LITERAL): no scenario string constant names a tenant-level or Dynamics 365 part number, except WINDOWS_STORE in two lists of free entitlements and COPILOT_STUDIO in 100, which never prices it' {
        $hits = [System.Collections.Generic.List[string]]::new()
        $checked = 0
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $script:ulRoot 'scenarios') -Filter '*.ps1')) {
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
            foreach ($lit in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)) {
                $v = [string]$lit.Value
                if ($v.Length -lt 3 -or $v.Length -gt 80 -or $v -match '\s') { continue }
                $checked++
                if (-not (Test-SkuIsAssessable -Sku $v -SkuData $script:ulSku)) { $hits.Add("$($f.Name) $v") }
            }
        }
        $checked | Should -BeGreaterThan 5000 -Because 'non-vacuity: every string constant of the scenario folder'
        @($hits | Sort-Object -Unique) | Should -Be @('060-AdminReview.ps1 WINDOWS_STORE', '100-CopilotAdoption.ps1 COPILOT_STUDIO', '274-UnattendedRpaReview.ps1 WINDOWS_STORE')
        (Get-SkuMonthlyPrice 'WINDOWS_STORE') | Should -Be 0 -Because 'both lists name it as a FREE entitlement; neither prices it'
        # COPILOT_STUDIO has been a tenant-level subscription since 2026-10-12 (the catalogue lists it; 187.50 a month for the tenant). 100 names it in
        # exactly two kinds of place and neither prices it: the card's tag, and the list of Copilot Studio part numbers ($copilotStudioSkus), which
        # 100 uses only as the operand of -in / -notin (the holder test, and the exclusion of Copilot Studio from the Copilot licence pick).
        $copilotAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:ulRoot 'scenarios\100-CopilotAdoption.ps1'), [ref]$null, [ref]$null)
        $studioLiterals = @($copilotAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -ceq 'COPILOT_STUDIO' }, $true))
        $studioLiterals.Count | Should -Be 2 -Because 'non-vacuity: the card tag and the fallback list'
        $targets = @($studioLiterals | ForEach-Object {
            $assignment = $_.Parent
            while ($assignment -and $assignment -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { $assignment = $assignment.Parent }
            if ($assignment) { $assignment.Left.Extent.Text } else { '' }
        } | Sort-Object)
        $targets | Should -Be @('$copilotStudioSkus', '$rec.Tag') -Because 'one literal is the tag, the other the fallback list'
        $studioUses = @($copilotAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -eq 'copilotStudioSkus' }, $true))
        $studioUses.Count | Should -BeGreaterThan 2 -Because 'non-vacuity: the assignment and the membership tests'
        $notMembership = @($studioUses | Where-Object {
            $holder = $_.Parent
            -not ($holder -is [System.Management.Automation.Language.AssignmentStatementAst]) -and
            -not ($holder -is [System.Management.Automation.Language.BinaryExpressionAst] -and
                  $holder.Operator -in @([System.Management.Automation.Language.TokenKind]::Iin, [System.Management.Automation.Language.TokenKind]::Inotin))
        })
        $notMembership.Count | Should -Be 0 -Because "100 reads the Copilot Studio list as a membership test only, never as a list to price or iterate: $(($notMembership | ForEach-Object { $_.Parent.Extent.Text }) -join ' ;; ')"
    }
    It 'the reasons hold (CATALOGUE and COVERAGE): the catalogue sets a scenario filters a held list by hold no tenant-level or Dynamics 365 part number' {
        # CopilotStudioSkus is not in this list since 2026-10-12: COPILOT_STUDIO is a tenant-level subscription now, and 100 reads that set only as a
        # membership test (the LITERAL pin above proves it). What is pinned instead is that the set holds the tenant-level part numbers and
        # nothing else, so leaving it out of the list is a decision and not an oversight.
        @($script:ulSku.CopilotStudioSkus).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the set exists'
        @($script:ulSku.CopilotStudioSkus | Where-Object { -not (Test-SkuIsTenantLevel -Sku $_ -SkuData $script:ulSku) }).Count | Should -Be 0 -Because 'every Copilot Studio part number is a tenant subscription (a price per tenant)'
        $names = @('SuiteIncludes', 'PlanCapabilities', 'SkuCoverageAliases', 'PlanCapabilityAliases', 'PremiumSuites', 'E3Suites', 'E5AddOns',
                   'CopilotProductivitySkus', 'CopilotBusinessSkus', 'CopilotSecuritySkus', 'M365E5FamilySkus', 'BusinessStandardNoTeamsSkus',
                   'BusinessStandardSkus', 'ExpensiveStandalone', 'CallingPlanSkus', 'TeamsPremiumSkus')
        foreach ($name in $names) {
            $set = $script:ulSku[$name]
            $set | Should -Not -BeNullOrEmpty -Because "$name is a catalogue set"
            $keys = @(if ($set -is [System.Collections.IDictionary]) { $set.Keys } else { $set })
            $keys.Count | Should -BeGreaterThan 0 -Because $name
            @($keys | Where-Object { $_ -is [string] -and -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) }).Count | Should -Be 0 -Because "$name holds only assessable part numbers"
        }
        # the two helper lists the scenarios filter by
        $premiumSet = Get-PremiumSuiteSet -SkuData $script:ulSku -IncludeBusinessFamily
        $helperLists = @{ 'Get-WindowsStandaloneSkus' = @(Get-WindowsStandaloneSkus); 'Get-PremiumSuiteSet' = @($premiumSet) }
        foreach ($name in $helperLists.Keys) {
            $helperLists[$name].Count | Should -BeGreaterThan 3 -Because "non-vacuity: $name"
            @($helperLists[$name] | Where-Object { -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) }).Count | Should -Be 0 -Because "$name holds only assessable part numbers"
        }
        # the coverage relation: every suite component and alias target 070 and 185 compare a held licence against
        $tokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $script:ulSku.SuiteIncludes.Keys) { foreach ($t in @($script:ulSku.SuiteIncludes[$k])) { [void]$tokens.Add([string]$t) } }
        foreach ($map in @($script:ulSku.SkuCoverageAliases, $script:ulSku.PlanCapabilityAliases)) {
            foreach ($k in $map.Keys) { [void]$tokens.Add([string]$k); [void]$tokens.Add([string]$map[$k]) }
        }
        $tokens.Count | Should -BeGreaterThan 100 -Because 'non-vacuity'
        @($tokens | Where-Object { -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) }).Count | Should -Be 0 -Because 'a held Dynamics licence is never covered by a suite, so 070 never flags it'
        # CONTROL: the check can fail -- the sets the catalogue prices and names DO hold such part numbers
        @($script:ulSku.MonthlyPrices.Keys | Where-Object { -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) }).Count | Should -BeGreaterThan 10
        @($script:ulSku.FriendlyNames.Keys | Where-Object { -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) }).Count | Should -BeGreaterThan 50
    }
    It 'the reasons hold (MAILBOX): no tenant-level or Dynamics 365 part number in the catalogue grants a mailbox' {
        $all = @(@($script:ulSku.FriendlyNames.Keys) + @($script:ulSku.MonthlyPrices.Keys) | Sort-Object -Unique | Where-Object { -not (Test-SkuIsAssessable -Sku $_ -SkuData $script:ulSku) })
        $all.Count | Should -BeGreaterThan 100 -Because 'non-vacuity: every part number the catalogue names or prices that this audit counts aside'
        @($all | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $script:ulSku }).Count | Should -Be 0
        Test-SkuGrantsMailbox -Sku 'SPE_E3' -SkuData $script:ulSku | Should -BeTrue -Because 'CONTROL: the predicate can say yes'
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------
# 4. The behavioural twin pin. The same seats with and without a licence the audit counts aside, EVERY scenario through the real engine:
#    no money field (tag, tier, savings, confidence, priority, claim stamp) moves, and no card prints the licence's price outside the
#    clause. This is the end-to-end form of the rule: it finds a leak no source scan can see (a price read through a helper, a list built
#    in another file), on the seats it covers.
#
#    The stacks are chosen so that no GATE reads the licence as a licence of its own kind. Four by-design gates do, and they are the
#    class's known flips, not leaks (the sweep lists them against master, where an unpriced Dynamics licence flips the same gates):
#      * identity-only stacks (Entra ID P1 / P2, EMS, Governance, the Entra Suite): a Dynamics licence is not an identity licence, so
#        050 reads the stack as add-ons and its Savings-0 card stands later cards down, and 030 / 040 / 060 stop saying "identity only";
#      * stacks of free-only licences: a zero cost beside a Dynamics licence is "no Microsoft 365 cost", not "free SKU only";
#      * licences that grant no mailbox (Microsoft 365 F1, Teams Rooms): an unknown licence is assumed to, so a compliance note drops;
#      * unattended (RPA) licences: a co-held paid licence turns a human-use review into a co-hold review.
# ---------------------------------------------------------------------------------------------------------------------------------------

Describe 'Behavioural twin pin -- the same seats with and without a licence the audit counts aside (the claiming routes move by exactly the licence''s price, nothing else moves)' {
    BeforeAll {
        $wantedShapes = @(
            'nonGuestNoAct', 'nonGuestDormant', 'nonGuestDormantAdmin', 'nonGuestNever', 'nonGuestActive', 'nonGuestEmailOnly', 'nonGuestMac',
            'nonGuestSharedMbxBig', 'nonGuestDormantRecv', 'nonGuestLowTeams', 'gMbx', 'gMbxHold', 'gMbxB2b', 'gNoMbx', 'gActive', 'gDormant', 'gNever',
            'gEmailOnly', 'gSharedMbx', 'roomPlain', 'roomHold', 'roomBig', 'disabledPlain', 'disabledShared', 'disabledHold', 'exForwardEmailOnly',
            'exForwardDormant', 'exMeasuredQuiet', 'exMeasuredBig', 'exMeasuredLegacy', 'exLegacyForward', 'exLegacyWeb', 'exLegacyHold')
        $script:twShapes = [System.Collections.Generic.List[string]]::new()
        foreach ($shape in $wantedShapes) {
            try { [void](New-UlSeat -Shape $shape -Skus @('SPE_E3')); $script:twShapes.Add($shape) } catch { }
        }
        $script:twStacks = @(
            'SPE_E3', 'SPE_E5', 'ENTERPRISEPACK', 'SPB', 'EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'SPE_E3+EMS', 'SPE_E3+POWER_BI_PRO',
            'SPE_E3+VISIOCLIENT', 'SPE_E5+MCOMEETADV', 'EXCHANGESTANDARD+EXCHANGEARCHIVE_ADDON', 'ENTERPRISEPACK+EMS+WIN10_PRO_ENT_SUB',
            # a room beside a suite (160's booked arm), the standalone Teams licence (091), and the F-series stack 195 folds into E3
            'Microsoft_Teams_Rooms_Pro+SPE_E3', 'Microsoft_Teams_Enterprise_New',
            'SPE_F1+OFFICESUBSCRIPTION+INTUNE_A+AAD_PREMIUM+EXCHANGEENTERPRISE+ATP_ENTERPRISE')

        function script:Get-UlAll {
            param([string]$Shape, [string[]]$Skus)
            $seat = New-UlSeat -Shape $Shape -Skus $Skus
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:ulScenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape / $($Skus -join '+')" }
            return , $recs
        }
        # Every difference in a money field between two result sets, as 'shape|stack|tag|field' strings.
        function script:Get-UlMoneyDiffs {
            param([string]$Shape, [string]$Stack, $Without, $With, [string[]]$Extra, [decimal]$Annual = 0, [decimal]$Dynamics = 0, [string[]]$DynSkus = @(), $Claims = $null)
            $out = [System.Collections.Generic.List[string]]::new()
            $a = @($Without); $b = @($With)
            $n = [Math]::Max($a.Count, $b.Count)
            for ($i = 0; $i -lt $n; $i++) {
                $x = if ($i -lt $a.Count) { $a[$i] } else { $null }
                $y = if ($i -lt $b.Count) { $b[$i] } else { $null }
                # A card that appears or disappears is money when it books (Savings above 0) or is Tier 1 (a Tier-1 card at Savings 0 books the
                # whole AnnualCost). A Savings-0 review card is not: it is a flip of the gates named above, listed by the sweep, not a leak.
                if ($null -eq $x -or $null -eq $y) {
                    $solo = if ($x) { $x } else { $y }
                    if ($solo.Savings -gt 0 -or $solo.Tier -eq 1) { $out.Add("$Shape|$Stack|$($solo.Tag)|presence") }
                    continue
                }
                if ($x.Tag -ne $y.Tag) {
                    if ($x.Savings -gt 0 -or $x.Tier -eq 1 -or $y.Savings -gt 0 -or $y.Tier -eq 1) { $out.Add("$Shape|$Stack|$($x.Tag)/$($y.Tag)|tag") }
                    continue
                }
                # A rec that CLAIMS the licence (the routes that rest on sign-in evidence alone) is the one place money moves, and it moves by exactly the
                # licence's yearly price: the positive half of the pin. The seat without the licence can never carry the marker, and neither can a seat
                # whose extra licence is not a Dynamics 365 app licence (a tenant-level part number, an ordinary add-on).
                $xMarked = [bool]($x.Metadata -and $x.Metadata.ContainsKey('ClaimsUnassessedCost'))
                $yMarked = [bool]($y.Metadata -and $y.Metadata.ContainsKey('ClaimsUnassessedCost'))
                if ($xMarked -or $yMarked) {
                    if ($xMarked -or $Dynamics -le 0) { $out.Add("$Shape|$Stack|$($x.Tag)|unexpected-claim"); continue }
                    $base = if ([decimal]$x.Savings -gt 0) { [decimal]$x.Savings } else { $Annual }
                    if ([decimal]$y.Savings -ne ($base + $Dynamics)) { $out.Add("$Shape|$Stack|$($x.Tag)|claim-Savings") }
                    if ([decimal]$y.Metadata['ClaimsUnassessedCost'] -ne $Dynamics) { $out.Add("$Shape|$Stack|$($x.Tag)|claim-marker") }
                    $stampBefore = if ($x.Metadata -and $x.Metadata.ContainsKey('FlaggedSkus')) { @($x.Metadata['FlaggedSkus']) } else { @() }
                    $stampAfter = if ($y.Metadata -and $y.Metadata.ContainsKey('FlaggedSkus')) { @($y.Metadata['FlaggedSkus']) } else { @() }
                    $stampWant = ((@($stampBefore) + @($DynSkus)) | Sort-Object) -join ','
                    $stampGot = (@($stampAfter) | Sort-Object) -join ','
                    if ($stampGot -ne $stampWant) { $out.Add("$Shape|$Stack|$($x.Tag)|claim-FlaggedSkus") }
                    foreach ($f in 'Tier', 'ComplianceCost', 'Confidence', 'Priority') {
                        $va = $x.$f; $vb = $y.$f
                        $same = if ($va -is [decimal] -or $vb -is [decimal] -or $va -is [double] -or $vb -is [double]) { [decimal]$va -eq [decimal]$vb } else { "$va" -eq "$vb" }
                        if (-not $same) { $out.Add("$Shape|$Stack|$($x.Tag)|claim-$f") }
                    }
                    if ($null -ne $Claims) { $Claims.Add("$Shape|$($x.Tag)") }
                    continue
                }
                foreach ($f in 'Tier', 'Savings', 'ComplianceCost', 'Confidence', 'Priority') {
                    $va = $x.$f; $vb = $y.$f
                    $same = if ($va -is [decimal] -or $vb -is [decimal] -or $va -is [double] -or $vb -is [double]) { [decimal]$va -eq [decimal]$vb } else { "$va" -eq "$vb" }
                    if (-not $same) { $out.Add("$Shape|$Stack|$($x.Tag)|$f") }
                }
                $fa = if ($x.Metadata -and $x.Metadata.ContainsKey('FlaggedSkus')) { (@($x.Metadata['FlaggedSkus']) | Sort-Object) -join ',' } else { '' }
                $fb = if ($y.Metadata -and $y.Metadata.ContainsKey('FlaggedSkus')) { (@($y.Metadata['FlaggedSkus']) | Sort-Object) -join ',' } else { '' }
                if ($fa -ne $fb) { $out.Add("$Shape|$Stack|$($x.Tag)|FlaggedSkus") }
            }
            return , $out.ToArray()
        }
        # All the diffs for one extra licence over every shape x stack. $script:twWithout caches the unextended results.
        $script:twWithout = @{}
        function script:Get-UlTwinDiffs {
            param([string[]]$ExtraSkus)
            $diffs = [System.Collections.Generic.List[string]]::new()
            $cards = [System.Collections.Generic.List[object]]::new()
            $claims = [System.Collections.Generic.List[string]]::new()
            foreach ($shape in $script:twShapes) {
                foreach ($stack in $script:twStacks) {
                    $skus = @($stack -split '\+')
                    $key = "$shape|$stack"
                    if (-not $script:twWithout.ContainsKey($key)) { $script:twWithout[$key] = Get-UlAll -Shape $shape -Skus $skus }
                    $with = Get-UlAll -Shape $shape -Skus ($skus + $ExtraSkus)
                    $twinCtx = (New-UlSeat -Shape $shape -Skus $skus).Ctx
                    $withCtx = (New-UlSeat -Shape $shape -Skus ($skus + $ExtraSkus)).Ctx
                    $dynYear = [decimal]$withCtx.UnassessedAnnualCost
                    $dynPriced = @($withCtx.UnassessedSkus | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
                    foreach ($diffLine in (Get-UlMoneyDiffs -Shape $shape -Stack $stack -Without $script:twWithout[$key] -With $with -Extra $ExtraSkus -Annual ([decimal]$twinCtx.AnnualCost) -Dynamics $dynYear -DynSkus $dynPriced -Claims $claims)) { $diffs.Add($diffLine) }
                    foreach ($rec in $with) { $cards.Add(@{ Shape = $shape; Stack = $stack; Skus = ($skus + $ExtraSkus); Rec = $rec }) }
                }
            }
            return @{ Diffs = $diffs.ToArray(); Cards = $cards.ToArray(); Claims = $claims.ToArray() }
        }
    }
    It 'the harness reaches a real spread of seats (non-vacuity)' {
        $script:twShapes.Count | Should -BeGreaterThan 25
        $script:twStacks.Count | Should -BeGreaterThan 10
    }
    It 'a priced Dynamics 365 licence moves no money field on any of the seats except through the claiming routes: tag, tier, savings, confidence, priority and claim stamp all match, and a claim moves its card by exactly the licence''s price' {
        $script:twDynResult = Get-UlTwinDiffs -ExtraSkus @($script:ulDyn)
        $result = $script:twDynResult
        $result.Cards.Count | Should -BeGreaterThan 500 -Because 'non-vacuity: cards compared'
        @($result.Claims).Count | Should -BeGreaterThan 20 -Because 'non-vacuity: the positive half of the pin compared claiming cards'
        @($result.Diffs) | Should -BeNullOrEmpty -Because "money moved when a licence the audit counts aside was added: $((@($result.Diffs) | Select-Object -First 12) -join ' ;; ')"
    }
    It 'the claim marker is carried by the claiming routes and by nothing else: every tag that carries it on this spread is one of the six, and each of the five this spread can reach does' {
        # DISABLED_ACCOUNT_REVIEW needs a tenant whose Exchange sweep missed the account; the spread's tenant verified it, so five of the six are reachable here.
        $result = if ($script:twDynResult) { $script:twDynResult } else { Get-UlTwinDiffs -ExtraSkus @($script:ulDyn) }
        $tags = @($result.Claims | ForEach-Object { ($_ -split '\|')[1] } | Sort-Object -Unique)
        $six = @('DISABLED_ACCOUNT', 'DISABLED_ACCOUNT_REVIEW', 'INACTIVE_HOLD', 'NEVER_SIGNED_IN', 'DORMANT', 'DORMANT_ADMIN')
        foreach ($tag in $tags) { $six | Should -Contain $tag -Because "$tag carries the claim marker but is not one of the routes that rest on sign-in evidence alone" }
        foreach ($tag in @('DISABLED_ACCOUNT', 'INACTIVE_HOLD', 'NEVER_SIGNED_IN', 'DORMANT', 'DORMANT_ADMIN')) {
            $tags | Should -Contain $tag -Because "non-vacuity: $tag is reached by the spread and claims"
        }
    }
    It 'a priced tenant-level part number moves no money field either' {
        $result = Get-UlTwinDiffs -ExtraSkus @($script:ulStorage)
        @($result.Diffs) | Should -BeNullOrEmpty -Because "money moved: $((@($result.Diffs) | Select-Object -First 12) -join ' ;; ')"
    }
    It 'CONTROL: an ordinary add-on DOES move money fields on the same seats, so the comparison can fail' {
        $result = Get-UlTwinDiffs -ExtraSkus @('POWER_BI_PRO')
        @($result.Diffs).Count | Should -BeGreaterThan 20 -Because 'Power BI Pro is carved out of right-sizes, claimed by reclaims and netted out of duplicates'
    }
    It 'no card prints the licence''s monthly or annual price anywhere outside the clause that says it is held (not in the figure, or claimed into it)' {
        $result = if ($script:twDynResult) { $script:twDynResult } else { Get-UlTwinDiffs -ExtraSkus @($script:ulDyn) }
        $monthly = [regex]::Escape(([decimal]91).ToString('N2', [cultureinfo]::InvariantCulture))
        $annual = [regex]::Escape(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))
        $rx = "(?<![0-9.,])($monthly|$annual)(?![0-9])"
        $printed = [System.Collections.Generic.List[string]]::new()
        $withClause = 0
        $clauseOf = @{}
        $reasons = @($script:ulReasonRecord, $script:ulReasonDormant, $script:ulReasonDisabled)
        foreach ($c in $result.Cards) {
            $text = [string]$c.Rec.Text
            if (-not $clauseOf.ContainsKey($c.Stack)) {
                # Every form a card can carry: the not-assessed sentence and parenthetical; the same words beside a BOOKED claim (a guest review next to a
                # sign-in-based removal says the licence is already included there); and the claimed ones, one per route (each states its own evidence).
                $forms = [System.Collections.Generic.List[string]]::new()
                $forms.Add((Get-UlClause -Skus $c.Skus)); $forms.Add((Get-UlClause -Skus $c.Skus -Inline))
                $forms.Add((Get-UlClause -Skus $c.Skus -PriorResults $script:ulBookedPriors)); $forms.Add((Get-UlClause -Skus $c.Skus -Inline -PriorResults $script:ulBookedPriors))
                foreach ($reason in $reasons) {
                    $forms.Add((Get-UlClause -Skus $c.Skus -Claimed -Reason $reason)); $forms.Add((Get-UlClause -Skus $c.Skus -Claimed -Inline -Reason $reason))
                }
                $clauseOf[$c.Stack] = @($forms | Where-Object { $_ })
            }
            $hit = $false
            $bare = $text
            foreach ($form in $clauseOf[$c.Stack]) { if ($bare.Contains($form)) { $hit = $true; $bare = $bare.Replace($form, '') } }
            if ($hit) { $withClause++ }
            if ($bare -match $rx) { $printed.Add("$($c.Shape)|$($c.Stack)|$($c.Rec.Tag)") }
        }
        $withClause | Should -BeGreaterThan 10 -Because 'non-vacuity: the clause is on cards, and the check strips it'
        @($printed | Sort-Object -Unique) | Should -BeNullOrEmpty -Because "a card prints the price of a licence that is in no figure: $((@($printed | Sort-Object -Unique) | Select-Object -First 8) -join ' ;; ')"
    }
    It 'CONTROL: the price check sees an ordinary licence''s price, which cards print as part of a figure' {
        $result = Get-UlTwinDiffs -ExtraSkus @('POWER_BI_PRO')
        $monthly = [regex]::Escape((Get-SkuMonthlyPrice 'POWER_BI_PRO').ToString('N2', [cultureinfo]::InvariantCulture))
        $rx = "(?<![0-9.,])$monthly(?![0-9])"
        @($result.Cards | Where-Object { ([string]$_.Rec.Text) -match $rx }).Count | Should -BeGreaterThan 0
    }
}


# ---------------------------------------------------------------------------------------------------------------------------------------
# 7. The first fix round of the same decision (2026-10-13): a booked claim is a fact the other cards on the row must agree with
# ---------------------------------------------------------------------------------------------------------------------------------------

Describe 'Test-UnassessedClaimBooked -- a Dynamics 365 claim that is BOOKED on this account: a Savings above 0 and a claim marker above 0, under any tag' {
    It 'is $false when there is nothing to read: no prior set, an empty one, one that is not a dictionary, a tag with no recs, null entries' {
        Test-UnassessedClaimBooked -PriorResults $null | Should -BeFalse
        Test-UnassessedClaimBooked | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @{} | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @('NEVER_SIGNED_IN', 'DORMANT') | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults 'NEVER_SIGNED_IN' | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @{ NEVER_SIGNED_IN = @() } | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @{ NEVER_SIGNED_IN = $null } | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @{ NEVER_SIGNED_IN = @($null, $null) } | Should -BeFalse
    }
    It 'is $false for a claimer that books nothing: a marker beside a Savings of 0 (stamped, then zeroed) is not a booked claim' {
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Savings 0) | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Savings -5) | Should -BeFalse
    }
    It 'is $false for a rec that books money but carries no marker, a marker that is not above 0, and a marker that is not a number' {
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Claim $null) | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Claim ([decimal]0)) | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Claim ([decimal]-5)) | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Claim 'not-a-number') | Should -BeFalse
    }
    It 'is $false for a rec whose Metadata lacks the key, is empty, is not a dictionary, or is absent altogether (a trimmed fixture), and for a rec with no Savings' {
        $stamped = [Recommendation]::new(); $stamped.Tag = 'NEVER_SIGNED_IN'; $stamped.Tier = 1; $stamped.Savings = 500
        $stamped.Metadata['FlaggedSkus'] = [string[]]@('SPE_E3')
        Test-UnassessedClaimBooked -PriorResults @{ NEVER_SIGNED_IN = @($stamped) } | Should -BeFalse -Because 'Metadata holds other keys, not the marker'
        $bare = [Recommendation]::new(); $bare.Tag = 'DORMANT'; $bare.Savings = 500
        Test-UnassessedClaimBooked -PriorResults @{ DORMANT = @($bare) } | Should -BeFalse -Because 'Metadata is empty'
        Test-UnassessedClaimBooked -PriorResults @{ DORMANT = @([PSCustomObject]@{ Tag = 'DORMANT'; Savings = 500 }) } | Should -BeFalse -Because 'no Metadata property at all'
        Test-UnassessedClaimBooked -PriorResults @{ DORMANT = @([PSCustomObject]@{ Savings = 500; Metadata = 'not a dictionary' }) } | Should -BeFalse
        Test-UnassessedClaimBooked -PriorResults @{ DORMANT = @([PSCustomObject]@{ Metadata = @{ ClaimsUnassessedCost = 1092 } }) } | Should -BeFalse -Because 'no Savings property'
    }
    It 'is $true for a booked claim, whatever the tag, the container or the hold: a rec in a hashtable of arrays, in the engine''s Dictionary of Lists, among cards that claim nothing, and one stamped HoldBlocked (there is no -HoldSafe reading: a hold-blocked claimer still books the licence, at Review)' {
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior) | Should -BeTrue
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Tag 'DORMANT_ADMIN') | Should -BeTrue
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -HoldBlocked) | Should -BeTrue
        $rec = (New-UlPrior).NEVER_SIGNED_IN[0]
        $dict = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new()
        $dict['NEVER_SIGNED_IN'] = [System.Collections.Generic.List[Recommendation]]::new()
        $dict['NEVER_SIGNED_IN'].Add($rec)
        Test-UnassessedClaimBooked -PriorResults $dict | Should -BeTrue
        $other = [Recommendation]::new(); $other.Tag = 'TEAMS_UNBUNDLING'; $other.Savings = 80; $other.Tier = 2
        Test-UnassessedClaimBooked -PriorResults @{ TEAMS_UNBUNDLING = @($other); NEVER_SIGNED_IN = @($null, $rec) } | Should -BeTrue -Because 'a null entry and a card that claims nothing do not hide the claim'
        Test-UnassessedClaimBooked -PriorResults (New-UlPrior -Claim '1092') | Should -BeTrue -Because 'a marker given as text that reads as a number still reads'
    }
    It 'reads a REAL claim: what 030, 040 and 010 emit on a Dynamics holder is a booked claim, and what the same seat without the licence emits is not' {
        foreach ($c in @(
                @{ Def = 'NEVER_SIGNED_IN'; Shape = 'nonGuestNever' }, @{ Def = 'DORMANT'; Shape = 'nonGuestDormant' }, @{ Def = 'DISABLED_ACCOUNT'; Shape = 'disabledPlain' })) {
            foreach ($skus in @(@('SPE_E3', $script:ulDyn), @($script:ulDyn), @('SPE_E3'))) {
                $recs = Get-UlRecs -Def $c.Def -Shape $c.Shape -Skus $skus
                $priors = @{}
                foreach ($r in $recs) {
                    if (-not $priors.ContainsKey($r.Tag)) { $priors[$r.Tag] = [System.Collections.Generic.List[object]]::new() }
                    $priors[$r.Tag].Add($r)
                }
                $priors.Count | Should -BeGreaterThan 0 -Because "non-vacuity: $($c.Def) fired on $($skus -join '+')"
                $want = $skus -contains $script:ulDyn
                Test-UnassessedClaimBooked -PriorResults $priors | Should -Be $want -Because "$($c.Def) on $($skus -join '+')"
            }
        }
    }
}

Describe '125-GuestReview beside a BOOKED Dynamics 365 claim -- the licence is already included in the removal next door, and a seat with no claimer keeps today''s sentence (the first fix round)' {
    It '<Name>: the guest review says the licence is already included in the whole-account removal another assessment books, exactly once, and never that it is not in the figure' -ForEach @(
        @{ Name = '030 -> 125, Microsoft 365 E3 + Sales'; Claimer = 'NEVER_SIGNED_IN'; Shape = 'gNever';   Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES') }
        @{ Name = '030 -> 125, Dynamics-only';            Claimer = 'NEVER_SIGNED_IN'; Shape = 'gNever';   Skus = @('DYN365_ENTERPRISE_SALES') }
        @{ Name = '040 -> 125, Microsoft 365 E3 + Sales'; Claimer = 'DORMANT';         Shape = 'gDormant'; Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES') }
        @{ Name = '040 -> 125, Dynamics-only';            Claimer = 'DORMANT';         Shape = 'gDormant'; Skus = @('DYN365_ENTERPRISE_SALES') }
    ) {
        $recs = Get-UlChain -Defs @($Claimer, 'GUEST_REVIEW') -Shape $Shape -Skus $Skus
        $claim = Get-UlCard -Recs $recs -Tag $Claimer -Def $Claimer -Shape $Shape -Skus $Skus
        $claim.Savings | Should -BeGreaterThan 0 -Because "non-vacuity: $Name reaches a booked claim"
        $claim.Metadata.ContainsKey('ClaimsUnassessedCost') | Should -BeTrue
        $guest = Get-UlCard -Recs $recs -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape $Shape -Skus $Skus
        $booked = Get-UlClause -Skus $Skus -PriorResults @{ $claim.Tag = @($claim) }
        $booked | Should -BeLike ' The account*, already included in the whole-account removal another assessment books for this account, so it is not counted again here.' -Because 'non-vacuity: the sentence the helper builds beside this claim'
        ([regex]::Matches($guest.Text, [regex]::Escape($booked.Trim()))).Count | Should -Be 1
        $guest.Text | Should -Not -BeLike '*does not assess*'
        $guest.Text | Should -Not -BeLike '*not in this figure*'
        $guest.Text | Should -Not -BeLike '*no figure is quoted*'
    }
    It '<Name>: the same guest with a sign-in and activity, so that no claimer fires, keeps today''s sentence byte for byte' -ForEach @(
        @{ Name = 'Microsoft 365 E3 + Sales'; Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES') }
        @{ Name = 'Dynamics-only';            Skus = @('DYN365_ENTERPRISE_SALES') }
    ) {
        $recs = Get-UlChain -Defs @('NEVER_SIGNED_IN', 'DORMANT', 'GUEST_REVIEW') -Shape 'gActive' -Skus $Skus
        @($recs | Where-Object { $_.Metadata.ContainsKey('ClaimsUnassessedCost') }).Count | Should -Be 0 -Because 'non-vacuity: no claimer fires on an active guest'
        $guest = Get-UlCard -Recs $recs -Tag 'GUEST_REVIEW' -Def 'GUEST_REVIEW' -Shape 'gActive' -Skus $Skus
        $today = Get-UlClause -Skus $Skus
        $today | Should -BeLike '* that this audit counts in spend and does not assess, so *'
        ([regex]::Matches($guest.Text, [regex]::Escape($today.Trim()))).Count | Should -Be 1
        $guest.Text | Should -Not -BeLike '*already included in the whole-account removal*'
    }
}

Describe 'Source pin -- every claim names its route''s own evidence, and every sentence that does not claim reads the priors (the first fix round)' {
    BeforeAll {
        function script:Get-UlSrcCalls {
            param([string]$File, [string]$Name)
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$tokens, [ref]$errors)
            if (@($errors).Count -gt 0) { throw "$File does not parse" }
            return @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $Name }, $true))
        }
        function script:Get-UlSrcArg {
            param($Call, [string]$Param)
            $els = @($Call.CommandElements)
            for ($i = 0; $i -lt $els.Count; $i++) {
                if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i].ParameterName -eq $Param) {
                    if ($els[$i].Argument) { return $els[$i].Argument }
                    if ($i + 1 -lt $els.Count) { return $els[$i + 1] }
                }
            }
            return $null
        }
    }
    It 'each claiming scenario writes its route''s evidence once, in one local, and passes it at every claim site (010 three times, 030 once, 040 twice), equal to the words the tests pin' {
        $table = @(
            @{ File = '010-DisabledAccount.ps1'; Var = 'claimReason010'; Want = $script:ulReasonDisabled; Sites = 3 }
            @{ File = '030-NeverSignedIn.ps1';   Var = 'claimReason030'; Want = $script:ulReasonRecord;    Sites = 1 }
            @{ File = '040-Dormant.ps1';         Var = 'claimReason040'; Want = $script:ulReasonDormant;  Sites = 2 })
        foreach ($row in $table) {
            $path = Join-Path $script:ulRoot "scenarios\$($row.File)"
            $source = [System.IO.File]::ReadAllText($path)
            $pattern = '(?m)^\s*\$' + $row.Var + '\s*=\s*''([^'']*)''\s*$'
            $assign = [regex]::Matches($source, $pattern)
            $assign.Count | Should -Be 1 -Because "$($row.File) writes the reason once"
            $assign[0].Groups[1].Value | Should -BeExactly $row.Want
            $calls = @(Get-UlSrcCalls -File $path -Name 'Add-UnassessedLicenceClaim')
            $calls.Count | Should -Be $row.Sites -Because "$($row.File) claim sites"
            foreach ($call in $calls) {
                $arg = Get-UlSrcArg -Call $call -Param 'Reason'
                $arg | Should -Not -BeNullOrEmpty -Because "$($row.File) line $($call.Extent.StartLineNumber): a claim without its route's evidence"
                $arg | Should -BeOfType [System.Management.Automation.Language.VariableExpressionAst]
                $arg.VariablePath.UserPath | Should -BeExactly $row.Var
            }
        }
        # CONTROL: the pin can fail -- no other scenario claims, so a new claimer is a new row in this table
        $claimers = @(Get-ChildItem (Join-Path $script:ulRoot 'scenarios') -Filter '*.ps1' |
            Where-Object { @(Get-UlSrcCalls -File $_.FullName -Name 'Add-UnassessedLicenceClaim').Count -gt 0 } | ForEach-Object { $_.Name })
        (($claimers | Sort-Object) -join ',') | Should -BeExactly '010-DisabledAccount.ps1,030-NeverSignedIn.ps1,040-Dormant.ps1'
    }
    It 'every call of Get-UnassessedLicenceClause in a scenario passes -PriorResults $priorResults (ten of them), and none passes -Claimed: the claimed sentence is built by the helper, never by a scenario' {
        $total = 0
        foreach ($file in (Get-ChildItem (Join-Path $script:ulRoot 'scenarios') -Filter '*.ps1')) {
            foreach ($call in @(Get-UlSrcCalls -File $file.FullName -Name 'Get-UnassessedLicenceClause')) {
                $total++
                $arg = Get-UlSrcArg -Call $call -Param 'PriorResults'
                $arg | Should -Not -BeNullOrEmpty -Because "$($file.Name) line $($call.Extent.StartLineNumber) builds the sentence without reading the priors"
                $arg.VariablePath.UserPath | Should -BeExactly 'priorResults'
                @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Claimed' }).Count | Should -Be 0
            }
        }
        $total | Should -Be 10 -Because 'non-vacuity: the ten callers (010 twice, 025, 030, 040, 091, 125, 130, 160, 275)'
    }
}
