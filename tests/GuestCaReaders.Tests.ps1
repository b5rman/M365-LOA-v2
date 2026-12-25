Describe 'Guest claim readers' {
    BeforeAll {
        $root=Split-Path $PSScriptRoot
        foreach ($module in 'Helpers','ScenarioEngine','UserContext','OutputWriter','TagDisplay') {
            Import-Module "$root/modules/$module.psm1" -DisableNameChecking -Force
        }
        . "$PSScriptRoot/B1Parity/B1CardRoutes.ps1"
        $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
        $script:catalog=Initialize-SkuData -ScriptRoot $root
        $rules=@(Import-Scenarios "$root/scenarios")
        $calls=foreach ($file in Get-ChildItem "$root/scenarios/*.ps1") {
            $number=[int]$file.Name.Substring(0,3)
            if ($number -le 125) { continue }
            $tree=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$null,[ref]$null)
            $nodes=$tree.FindAll({param($n)
                $n -is [Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -in 'Test-SkuClaimedByPrior','Test-WholeAccountRouteBooked','Get-PriorClaimedSkus'
            },$true)
            foreach ($node in $nodes) {
                $parts=$node.CommandElements
                $tags=@()
                if ($node.GetCommandName() -eq 'Test-SkuClaimedByPrior') {
                    $index=[array]::IndexOf($parts.Extent.Text,'-Tags')
                    if ($index -lt 0) { throw "No tag scope $number" }
                    $arg=$parts[$index+1]
                    if ($arg -is [Management.Automation.Language.VariableExpressionAst]) {
                        $assignment=@($tree.FindAll({param($n)
                            $n -is [Management.Automation.Language.AssignmentStatementAst] -and
                                $n.Left.Extent.Text -eq $arg.Extent.Text
                        },$true))
                        if ($assignment.Count -ne 1) { throw "Unresolved tag list $number" }
                        $arg=$assignment[0].Right.Expression
                    }
                    $tags=@($arg.SafeGetValue())
                    if (!$tags.Count -or 'GUEST_REVIEW' -in $tags) { throw "Changed guest claim scope $number" }
                }
                @{Card=$number; Kind=$node.GetCommandName(); Hold=('-HoldSafe' -in $parts.Extent.Text); Tags=$tags}
            }
        }
    }

    It 'covers every direct later claim call' {
        $calls.Count | Should -Be 70
        $groups=@{
            'Get-PriorClaimedSkus'=@(130,160,170,178,185,190,205,210,225,255,256,260,265,283)
            'Test-SkuClaimedByPrior'=@(140,145,160,175,176,180,185,190,195,200,205,210,215,220,225,230,232,240,250,255,256,260,271,275,278,279)
            'Test-WholeAccountRouteBooked'=@(142,170,200,215,225,235,245,270,271,274,279,280,283,285)
        }
        foreach ($key in $groups.Keys) {
            @($calls|Where-Object {$_.Kind -eq $key}|ForEach-Object Card|Sort-Object -Unique) | Should -Be $groups[$key]
        }
    }

    It 'distinguishes <State> at each actual tag scope and hold setting' -ForEach @(
        @{State='Tier 1';Tier=1;Paid=$true;Held=$false}
        @{State='held Tier 1';Tier=1;Paid=$true;Held=$true}
        @{State='unstamped positive Tier 2';Tier=2;Paid=$true;Held=$false}
        @{State='exhausted Tier 2';Tier=2;Paid=$false;Held=$false}
    ) {
        $metadata=@{HoldBlocked=$Held}
        if ($Tier -eq 1) { $metadata.FlaggedSkus=@('SPE_E3') }
        $prior=@{GUEST_REVIEW=@([pscustomobject]@{Savings=[decimal][int]$Paid;Tier=$Tier;Metadata=$metadata;Confidence='Review'})}
        foreach ($call in $calls) {
            $safe=$call.Hold
            switch ($call.Kind) {
                'Get-PriorClaimedSkus' {
                    $skus=Get-PriorClaimedSkus $prior -HoldSafe:$safe
                    ($skus -contains 'SPE_E3') | Should -Be ($Tier -eq 1 -and !($safe -and $Held)) -Because $call.Card
                }
                'Test-WholeAccountRouteBooked' {
                    Test-WholeAccountRouteBooked $prior | Should -Be $Paid -Because $call.Card
                }
                'Test-SkuClaimedByPrior' {
                    Test-SkuClaimedByPrior $prior $call.Tags SPE_E3 -HoldSafe:$safe | Should -BeFalse -Because $call.Card
                    # Give each tag a sole claim while retaining the caller's full search scope.
                    foreach ($tag in $call.Tags) {
                        $other=@{}
                        $other[$tag]=@([pscustomobject]@{Savings=1d;Metadata=@{FlaggedSkus=@('SPE_E3');HoldBlocked=$Held}})
                        Test-SkuClaimedByPrior $other $call.Tags SPE_E3 -HoldSafe:$safe |
                            Should -Be (!($safe -and $Held)) -Because "card $($call.Card) checks $tag"
                    }
                }
            }
        }
    }

    It 'preserves single ownership between <First> and <Second> beside <State>' -ForEach @(
        foreach ($pair in @(@{First=200;Second=232;Skus='SPE_E3','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE';Amount=32.76d;Alone=58.08d},
                            @{First=205;Second=278;Skus='EXCHANGESTANDARD','OFFICESUBSCRIPTION';Amount=21.24d;Alone=83.16d})) {
            foreach ($state in 'Absent','Full','Net','Zero') {
                $pair+@{State=$state}
            }
        }
    ) {
        $seat=New-B1Seat -Skus $Skus -Upn synthetic -MailboxMb 100 -Family Business
        $seat.Ctx.IsGuest=$seat.Ctx.IsGuestWithLicense=$true
        $seat.Ctx.UserType='Guest'
        $seat.Tenant.BusinessFamilyConsumed=10
        $seat.Tenant.AdminRolesComplete=$true
        $firstDef=$rules|Where-Object Priority -eq $First
        $secondDef=$rules|Where-Object Priority -eq $Second
        $control=Invoke-B1CardSeat $seat @($secondDef)
        $control.Row.'Estimated Annual Savings (EUR)' | Should -Be $Alone
        # These are isolated predicate witnesses. Only the mapped matrix
        # determines whether a zero guest arises for the actual licence stack.
        $prior=@{}
        if ($State -ne 'Absent') {
            $md=@{}
            if ($State -eq 'Full') { $md.FlaggedSkus=$Skus }
            $prior.GUEST_REVIEW=@(@{Metadata=$md;Savings=$(if($State -eq 'Zero'){0d}else{1d});Tier=$(if($State -eq 'Full'){1}else{2})})
        }
        $ordered=@(& $firstDef.Evaluate $seat.Ctx $prior $seat.Tenant|Where-Object {$_})
        if ($ordered.Count) { $prior[$firstDef.Tag]=$ordered }
        $later=@(& $secondDef.Evaluate $seat.Ctx $prior $seat.Tenant|Where-Object {$_})
        if ($State -in 'Full','Net') {
            $ordered.Count | Should -Be 0
            $later.Count | Should -Be 0
        } else {
            $ordered.Count | Should -Be 1
            $ordered[0].Savings | Should -Be $Amount
            @($later | Where-Object Savings -gt 0).Count | Should -Be 0
        }
    }
}
