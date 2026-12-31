param([string]$ArchiveName)

BeforeAll {
    $driver = Join-Path $PSScriptRoot B1Parity
    . "$driver/GuestCaCases.ps1"
    . "$driver/GuestCaDelta.ps1"
    $ledger = Get-GuestCaLedger
}

Describe 'H0 independent expectations' -Tag Contract {
    It 'reads decimal cents identically from JSON and CSV and rejects a fractional cent' {
        ConvertTo-GuestCaCents (ConvertFrom-Json '434.04') | Should -Be 43404
        ConvertTo-GuestCaCents '434.04' | Should -Be 43404
        { ConvertTo-GuestCaCents (ConvertFrom-Json '434.041') } | Should -Throw '*Fractional cent*'
        { ConvertTo-GuestCaCents '434.041' } | Should -Throw '*Fractional cent*'
    }
    It 'keeps the original and future role prices separate' {
        $ledger.Count | Should -Be 14
        $ledger.FirstOut.Current | Should -Be 43404
        $ledger.FirstOut.Future | Should -Be 35712
        $ledger.SecondOut | Should -Not -BeNullOrEmpty
        $ledger.ShortOut.Current | Should -Be 35712
        $ledger.HiddenOut.Current | Should -Be 35712
        $ledger.RiskOut.Future | Should -Be 43404
        $ledger.HolderOut.Future | Should -Be 43404
    }
    It 'pins one frozen guest text per schedule and variant' {
        $pins=Import-Csv "$driver/GuestCaText.csv"
        $pins.Count | Should -Be 32
        foreach ($schedule in $ledger.Keys) {
            $variants=@('Main')
            if ($schedule -in 'DirectIn','DirectOut','List') {
                $variants+=@(Get-GuestCaVariantLedger | ForEach-Object Name)
            }
            $items=@($pins | Where-Object Case -CEQ $schedule)
            @($items.Variant | Sort-Object) | Should -BeExactly @($variants | Sort-Object)
        }
    }
    It 'preserves an independent change in each direction despite an identical sum' {
        $a = @{Rows=@(@{Savings=1.00d},@{Savings=2.00d})}
        $b = @{Rows=@(@{Savings=1.01d},@{Savings=1.99d})}
        @(Compare-GuestCaRecord $a $b) | Should -Be @('Rows')
    }
    It 'distinguishes absence, nulls and reordered sequences while ignoring dictionary key order' {
        $a = @{Stamps=@{a=1;b=2};Rows=@(1,2);Extra=$null}
        $b = @{Rows=@(2,1);Stamps=@{b=2;a=1}}
        @(Compare-GuestCaRecord $a $b) | Should -Be @('Extra','Rows')
    }
}

Describe 'H0 same replies through the real mapping and booking workers' -Tag Financial {
    BeforeAll {
        . "$driver/Compare.ps1"
        $root=Split-Path $PSScriptRoot
        $work=$TestDrive
        if ($ArchiveName) {
            if ($ArchiveName -notmatch '^[a-zA-Z0-9_-]+$') { throw 'Invalid archive name' }
            $work=(New-Item -ItemType Directory -Path "$root/output/H0/$ArchiveName").FullName
        }
        $master=New-GuestCaReference $root $TestDrive
        $replay=New-GuestCaReference $root (New-Item "$TestDrive/replay" -ItemType Directory).FullName
        $working=New-B1Tree $root $TestDrive working -Candidate
        if (@($master,$replay,$working | Sort-Object -Unique).Count -ne 3) { throw 'Trees must be isolated' }
        $results=@{}
        # A failed literal stops the run before the working arm is evaluated.
        foreach ($name in $ledger.Keys) {
            $base=Invoke-GuestCaArm $master "$work/$name-A" $name
            Assert-GuestCaBaseline $base $ledger[$name]
            if ($name -in 'DirectIn','DirectOut','List') { Assert-GuestCaVariants $base }
            if ($name -eq 'FirstOut') {
                $second=Invoke-GuestCaArm $replay "$work/$name-Replay" $name
                $diff=@(Compare-GuestCaRecord $base $second)
                if ($diff) { throw "Master self-comparison failed on $diff" }
            }
            # Declared difference: the renamed SharePoint row, set once every check of the frozen record has passed.
            Set-FrozenSummaryLabel $base
            $results[$name]=$base
        }
    }

    It 'replays the archived first-page schedule at the original amount' {
        ConvertTo-GuestCaCents $results.FirstOut.Rows[3].Savings | Should -Be 43404
        ConvertTo-GuestCaCents $second.Rows[3].Savings | Should -Be 43404
        $results.FirstOut.Assessed | Should -Be 0
        $results.FirstOut.Committed | Should -Be 0
        $results.FirstOut.Additional | Should -Be 0
    }

    It 'matches every field after the declared guest changes for <Name>' -ForEach @(
        'FirstOut','SecondOut','FirstIn','ShortOut','ShortIn','HiddenOut','CompleteOut','CompleteIn',
        'HolderOut','HolderIn','RiskOut','DirectIn','DirectOut','List' | ForEach-Object { @{Name=$_} }
    ) {
        $actual=Invoke-GuestCaArm $working "$work/$Name-B" $Name
        $baseline=$results[$Name]
        @($baseline.psbase.Keys) | Should -Contain 'Alternatives'
        @($baseline.psbase.Keys) | Should -Contain 'Export'
        $expected=Get-GuestCaExpected $baseline $actual $ledger[$Name] $results.DirectOut
        @(Compare-GuestCaRecord $expected $actual) | Should -BeNullOrEmpty -Because $Name
        if ($ledger[$Name].Current -ne $ledger[$Name].Future) {
            # Book exports the main row before presentation. Only the reviewed
            # variants get split text, verified separately by Set-GuestCaWording.
            foreach ($arm in $baseline,$actual) {
                $arm.Export[3].'Assessment Summary' | Should -BeNullOrEmpty
                $arm.Export[3].'Assessment Details' | Should -BeNullOrEmpty
            }
            $delta=@(Compare-GuestCaRecord $baseline $actual)
            $delta | Should -Contain 'Rows'
            $delta | Should -Contain 'Summary'
            $delta | Should -Contain 'Packages'
            $delta | Should -Contain 'Export'
        }
    }

    # One corrupted record on BOTH sides defeats parity. The frozen facts
    # must still detect it without consulting the working arm.
    It 'detects shared drift in <Field> against the frozen reference' -ForEach @(
        @{Field='ordinary wording'; ErrorText='guest text'; Change={param($r) $r.Rows[3].Cards[0].Text+='.'}}
        @{Field='variant wording'; ErrorText='guest text'; Change={param($r) $r.GuestVariants.Small.Cards[0].Text+='.'}}
        @{Field='break-even tier'; ErrorText='tier or claim'; Change={param($r) $r.GuestVariants.BreakEven.Cards[0].Tier=2}}
        @{Field='small tier'; ErrorText='tier or claim'; Change={param($r) $r.GuestVariants.Small.Cards[0].Tier=1}}
        @{Field='guest claim'; ErrorText='tier or claim'; Change={param($r) $r.GuestVariants.NoMail.Cards[1].Claim=@()}}
        @{Field='prior claim'; ErrorText='tier or claim'; Change={param($r) $r.GuestVariants.AddOn.Cards[0].Claim=@()}}
        @{Field='add-on split'; ErrorText='Add-on allocation'; Change={param($r)
            $r.GuestVariants.AddOn.Cards[0].Savings+=0.01
            $r.GuestVariants.AddOn.Cards[1].Savings-=0.01
        }}
    ) {
        $record=$results.DirectIn | ConvertTo-Json -Depth 80 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
        Assert-GuestCaBaseline $record $ledger.DirectIn
        Assert-GuestCaVariants $record
        & $Change $record
        {
            Assert-GuestCaBaseline $record $ledger.DirectIn
            Assert-GuestCaVariants $record
        } | Should -Throw "*$ErrorText*"
    }

    # Each fault starts from a separate round trip of untouched master evidence.
    # Require the affected key, rather than accepting an unrelated exception.
    It 'rejects <Fault> in <Key>' -ForEach @(
        @{Fault='one cent'; Key='Rows'; Damage={param($r) $r.Rows[3].Cards[0].Savings+=0.01}}
        @{Fault='opposite cents'; Key='Rows'; Damage={param($r) $r.Rows[5].Savings+=0.01; $r.Rows[7].Savings-=0.01}}
        @{Fault='missing claim'; Key='GuestVariants'; Damage={param($r) $r.GuestVariants.Shared.Cards.Where({$_.Tag -eq 'NON_HUMAN_PREMIUM'})[0].Claim=@()}}
        @{Fault='guest wording'; Key='Rows'; Damage={param($r) $r.Rows[3].Cards[0].Text='Confirmed'}}
        @{Fault='lost marker'; Key='Stamps'; Damage={param($r) $r.Stamps[3].MissingDataSources=@()}}
        @{Fault='false match'; Key='Views'; Damage={param($r) $r.Views[3].General.State='Covered'}}
        @{Fault='changed CSV'; Key='Export'; Damage={param($r) $r.Export[3].'Estimated Annual Savings (EUR)'='0.00'}}
        @{Fault='summary amount'; Key='Summary'; Damage={param($r) $r.Summary[1].'Annual Amount (EUR)'=0}}
        @{Fault='package member'; Key='Packages'; Damage={param($r) $r.Packages[0].Members[0].Position='wrong'}}
        @{Fault='package amount'; Key='Packages'; Damage={param($r) $r.Packages[0].Amount+=0.01}}
        @{Fault='lost compliance'; Key='ComplianceLane'; Damage={param($r) $r.ComplianceLane=@()}}
        @{Fault='lost alternatives'; Key='Alternatives'; Damage={param($r) $r.Alternatives=@()}}
        @{Fault='commitment'; Key='Committed'; Damage={param($r) $r.Committed+=0.01}}
        @{Fault='extra saving'; Key='Additional'; Damage={param($r) $r.Additional+=0.01}}
        @{Fault='wrong page'; Key='Requests'; Damage={param($r) $r.Requests=@()}}
        @{Fault='wrong charge'; Key='Rows'; Damage={param($r) $r.Rows[4].Compliance=0}}
        @{Fault='confidence'; Key='Rows'; Damage={param($r) $r.Rows[3].Cards[0].Confidence='High'}}
        @{Fault='changed tier'; Key='Rows'; Damage={param($r) $r.Rows[3].Cards[0].Tier=1}}
    ) {
        $source=switch ($Key) {
            GuestVariants { $results.DirectIn }
            Alternatives { $results.CompleteOut }
            default { $results.ShortOut }
        }
        $copy=ConvertTo-Json -InputObject $source -Depth 80 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
        @(Compare-GuestCaRecord $source $copy) | Should -BeNullOrEmpty
        & $Damage $copy
        @(Compare-GuestCaRecord $source $copy) | Should -Be @($Key)
    }
}

Describe 'H1 structured scope facts' -Tag H1Cause {
    BeforeAll {
        Import-Module (Join-Path (Split-Path $PSScriptRoot) 'modules/Helpers.psm1') -DisableNameChecking -Force
    }
    It 'exports the shared classifier' {
        (Get-Module Helpers).ExportedFunctions.Keys | Should -Contain 'Get-LoaCaPrecautionCause'
    }
    It 'ranks <Flags> without losing individual facts' -ForEach @(
        foreach ($bits in 0..7) {
            @{Flags=$bits;List=[bool]($bits -band 4);Role=[bool]($bits -band 2);Token=[bool]($bits -band 1)
              Expected=@('None','Inclusion','Role','Role','List','List','List','List')[$bits]}
        }
    ) {
        $markers=@('EntraCA','AdminRolesHighPriv','EntraCARisk','EntraRiskCARoles','EntraCAScopedGeneral','EntraCAGeneralOther')
        if ($Role) { $markers+='EntraCARoles' }
        if ($Token) { $markers+='EntraCAGeneral' }
        $ctx=@{MissingDataSources=$markers;MissingDataSourcesStr='EntraCAGeneral';CaScopeEvidence=@{General=@{Note='unresolved'}}}
        $r=Get-LoaCaPrecautionCause -Ctx $ctx -Tenant @{CaDataLoaded=!$List}
        $r.Cause | Should -BeExactly $Expected
        $r.ListFailed | Should -Be $List
        $r.RoleUnresolved | Should -Be $Role
        $r.GeneralToken | Should -Be $Token
        foreach ($fact in $r.ListFailed,$r.RoleUnresolved,$r.GeneralToken) { $fact | Should -BeOfType bool }
    }
    It 'uses the old Boolean conversion and accepts old contexts for <Case>' -ForEach @(
        @{Case='missing';InputTenant=@{};Expected='None'}
        @{Case='no tenant';InputTenant=$null;Expected='None'}
        @{Case='null flag';InputTenant=@{CaDataLoaded=$null};Expected='List'}
        @{Case='numeric zero';InputTenant=@{CaDataLoaded=0};Expected='List'}
        @{Case='nonempty string';InputTenant=@{CaDataLoaded='False'};Expected='None'}
    ) {
        (Get-LoaCaPrecautionCause -Ctx @{MissingDataSources=@('EntraCA')} -Tenant $InputTenant).Cause | Should -BeExactly $Expected
    }
}

Describe 'H1 guest eligibility and H2 isolated bookings' -Tag H1Parity {
    BeforeAll {
        . "$driver/Compare.ps1"
        $root=Split-Path $PSScriptRoot
        $reference=New-GuestCaReference $root $TestDrive
        $candidate=New-B1Tree $root $TestDrive candidate -Candidate
        $snapshots=foreach ($tree in $reference,$candidate) {
            $file=Join-Path $TestDrive ((Split-Path $tree -Leaf)+'.json')
            $log=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$driver/GuestCaSnapshot.ps1" $tree $file 2>&1
            if ($LASTEXITCODE -or !(Test-Path $file)) { throw "Guest snapshot failed. $($log -join ' ')" }
            Get-Content $file -Raw | ConvertFrom-Json -AsHashtable -DateKind String
        }
        $before,$after=$snapshots
    }
    It 'changes only the declared guest recommendations and keeps every 025 component in both profiles' {
        $before.Original.psbase.Count | Should -Be 100
        $expected=@{
            Inclusion=31632;Unavailable=31632;RoleIn=31632;RoleOut=31632;RoleBlanket=31632
            Mixed=31632;ListRole=31632;Partial=31632;Legacy=31632;NoMail=39912
            Alias=27744;NoMap=31632;DisabledWithP2=42600;Invited=31632
            GovernanceE5=61476;SameOff=44736;SameLive=44736;RoomPlus=73272
        }
        $ids=@(foreach ($profile in 'Standard','Secure') {
            foreach ($case in $expected.Keys) {
                $id="$profile/$case"
                $old=$before.Original[$id]
                $new=$after.Original[$id]
                $new.Measured | Should -BeFalse
                $new.Whole | Should -BeFalse
                $new.Residual | Should -BeTrue
                $new.Cards.Count | Should -Be 1
                $card=$new.Cards[0]
                (ConvertTo-GuestCaCents $old.Cards[0].Savings) | Should -Be ($expected[$case]+7692) -Because $id
                (ConvertTo-GuestCaCents $card.Savings) | Should -Be $expected[$case] -Because $id
                $card.Confidence | Should -Be Review
                $card.Tier | Should -Be 2
                $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
                $card.Metadata.RemediationIneligible | Should -BeNullOrEmpty
                $card.ComplianceCost | Should -Be 0
                $card.Text | Should -Match 'possible Entra ID P1'
                # Engine defaults and post-processing must leave the declared guest booking intact.
                foreach ($run in $before,$after) {
                    $final=$run.Public[$id]
                    $raw=$run.Original[$id].Cards[0]
                    $final.Count | Should -Be 1 -Because $id
                    $final[0].Tag | Should -BeExactly 'GUEST_REVIEW' -Because $id
                    $final[0].Savings | Should -Be $raw.Savings -Because $id
                    $final[0].Tier | Should -Be $raw.Tier -Because $id
                    $final[0].ComplianceCost | Should -Be $raw.ComplianceCost -Because $id
                }
                $after.Public[$id][0].Confidence | Should -BeExactly Review -Because $id
                $id
            }
            # H4. No financial changes on these seven controls. Specify the exact
            # copy corrections before comparing all fields, including metadata.
            foreach ($case in 'PartialMatch','NoSupplier','Governance','NonPaid','P2','GovernanceP2','Earlier') {
                $id="$profile/$case"
                $old=$before.Original[$id] | ConvertTo-Json -Depth 40 | ConvertFrom-Json -AsHashtable -DateKind String
                $card=$old.Cards[0]
                switch ($case) {
                    PartialMatch {
                        $card.Text=$card.Text.Replace(' Note: Conditional Access coverage was not measured on this run -- a dependency there would not appear in this assessment and could require an additional license; verify before acting.', '')
                    }
                    { $_ -in 'P2','GovernanceP2' } {
                        $note=' The estimate includes no replacement cost for Entra ID P1.'
                        $card.Text+=$note
                        $card.Metadata.CaScopeNote+=$note
                    }
                    Earlier {
                        $card.Text=$card.Text.Replace('The only replacement this assessment can price -- Exchange Online Plan 2 (€6.90/mo) at €6.90/mo (€82.80/yr) -- costs more than the license itself, so no saving is put forward.',
                            'A separate assessment already proposes removing the licenses. No additional guest saving is included.')
                    }
                    default {
                        $card.Text=$card.Text.Replace('The only replacement this assessment can price -- Exchange Online Plan 2 at €6.90/mo (€82.80/yr) -- costs more than the license itself, so no saving is put forward.',
                            'The alternative with Exchange Online Plan 2 would cost more. No guest saving is included.')
                    }
                }
                $card.Text | Should -Not -BeExactly $before.Original[$id].Cards[0].Text
                @(Compare-GuestCaRecord $old $after.Original[$id]) | Should -BeNullOrEmpty -Because $id
                $id
            }
        })
        @(Compare-GuestCaRecord $before.Original $after.Original | Sort-Object) | Should -BeExactly @($ids | Sort-Object)
        foreach ($profile in 'Standard','Secure') {
            $a=$after.Original
            $a["$profile/SharedSurvivor"].Survives | Should -BeTrue
            $a["$profile/Shared"].Survives | Should -BeFalse
            $a["$profile/Shared"].Final[0].Metadata.CaReplacement | Should -BeTrue
            $a["$profile/SharedBoundary"].Final[0].Savings | Should -Be 76.92
            $a["$profile/SharedMixed"].Cards[0].Text | Should -Match 'Conditional Access scope of this account'
            $a["$profile/SharedList"].Cards[0].Text | Should -Match 'Conditional Access policies'
            $a["$profile/Member"].Cards.Count | Should -Be 0
            $a["$profile/Disabled"].Cards.Count | Should -Be 0
            $a["$profile/Room"].Cards[0].Tag | Should -BeExactly 'GUEST_ROOM_REVIEW'
            $a["$profile/Free"].Cards[0].Savings | Should -Be 0
            $a["$profile/Earlier"].Cards[0].Savings | Should -Be 0
            $before.Original["$profile/NoMail"].Cards[0].Savings | Should -Be 476.04
            $a["$profile/GovernanceConfirmed"].Whole | Should -BeTrue
            $after.Preflight["$profile/Governance"].Suppliers | Should -Be @('ENTRA_ID_GOVERNANCE_P2')
        }
    }
    It 'separates measured coverage, possible need and effective suppliers for <Case>' -ForEach @(
        foreach ($case in 'Inclusion','RoleIn','RoleOut','RoleBlanket','Mixed','ListRole','Unavailable','Partial',
            'Legacy','NoMail','NoMap','Invited') { @{Case=$case;Possible=$true;Measured=$false;Supply='SPE_E3'} }
        foreach ($case in 'Exclusion','Blanket','Independent','Confirmed','PartialMatch') {
            @{Case=$case;Possible=$false;Measured=$true;Supply='SPE_E3'}
        }
        foreach ($case in 'Display','Risk','Clear','Covered','Earlier') {
            @{Case=$case;Possible=$false;Measured=$false;Supply='SPE_E3'}
        }
        foreach ($case in 'NoSupplier','DisabledPlan','RoomOnly') {
            @{Case=$case;Possible=$true;Measured=$false;Supply=''}
        }
        foreach ($case in 'P2','DisabledWithP2') { @{Case=$case;Possible=$true;Measured=$false;Supply='AAD_PREMIUM_P2'} }
        @{Case='Alias';Possible=$true;Measured=$false;Supply='Microsoft_365_E3_(no_Teams)'}
        @{Case='Governance';Possible=$true;Measured=$false;Supply=''}
        @{Case='GovernanceE5';Possible=$true;Measured=$false;Supply='SPE_E5'}
        @{Case='GovernanceP2';Possible=$true;Measured=$false;Supply='AAD_PREMIUM_P2'}
        @{Case='GovernanceConfirmed';Possible=$false;Measured=$true;Supply='ENTRA_ID_GOVERNANCE_P2'}
        @{Case='SameOff';Possible=$true;Measured=$false;Supply='EMS'}
        @{Case='SameLive';Possible=$true;Measured=$false;Supply='SPE_E3,EMS'}
        @{Case='P2off';Possible=$true;Measured=$false;Supply=''}
        @{Case='NonPaid';Possible=$true;Measured=$false;Supply=''}
        @{Case='RoomPlus';Possible=$true;Measured=$false;Supply='SPE_E3'}
        @{Case='Unpriced';Possible=$true;Measured=$false;Supply='SPE_E5_CALLINGMINUTES'}
    ) {
        foreach ($profile in 'Standard','Secure') {
            $id="$profile/$Case"
            $after.Original[$id].Cards.Count | Should -Be 1
            $after.Original[$id].Measured | Should -Be $Measured
            $after.Preflight[$id].Possible | Should -Be $Possible
            if ($Possible) {
                ($after.Preflight[$id].Eligible -join ',') | Should -BeExactly $Supply
            } else {
                $after.Preflight[$id].Eligible | Should -BeNullOrEmpty
                ($after.Preflight[$id].Suppliers -join ',') | Should -BeExactly $Supply
            }
        }
    }
}

Describe 'H2 guest route pricing' -Tag H2 {
    BeforeAll {
        $root=Split-Path $PSScriptRoot
        foreach ($module in 'Helpers','EntraCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay') {
            Import-Module "$root/modules/$module.psm1" -DisableNameChecking -Force
        }
        . "$driver/B1CardRoutes.ps1"
        $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
        $script:catalog=Initialize-SkuData -ScriptRoot $root
        $guestRule=@(Import-Scenarios "$root/scenarios" | Where-Object Priority -eq 125)
        if ($guestRule.Count -ne 1) { throw 'Missing guest producer' }
        function New-GuestRoute($Mode='Inclusion',$Skus=@('SPE_E3'),$Size=46000) {
            $s=New-B1CardSeat -Mode $Mode -Skus $Skus -Guest -Size $Size
            $s.Tenant.AdminRolesComplete=$true
            $s.Tenant.IncludeAssessmentText=$true
            if (!$Size) {
                $c=$s.Ctx
                $c.MailboxType='None'
                $c.EmailSend=$c.EmailRead=$c.EmailReceive=$c.EmailTotal=0
                $c.Email=[pscustomobject]@{'Send Count'=0;'Receive Count'=0;'Read Count'=0;'Meeting Created Count'=0;'Meeting Interacted Count'=0}
            }
            $s
        }
        function Get-GuestRoute($Seat,$Prior=@{}) {
            # Observe the actual two alternatives inside the engine, before the
            # renderer or row builder can obscure an incorrect losing route.
            & (Get-Module ScenarioEngine) {
                param($rule,$seat,$prior)
                $card=. $rule.Evaluate $seat.Ctx $prior $seat.Tenant
                [pscustomobject]@{
                    Card=$card; Whole=$guestWholeRouteValue125; Residual=$guestResidualRoute125
                    WholeCost=$guestWholeLegAnnual125; ResidualCost=$altAnnual
                    Prior=$guestPriorBooked125; ResidualWins=$guestResidualRouteWins125
                    Protected=$guestProtected025; Retained=$guestKeepRoute125
                }
            } $guestRule[0] $Seat $Prior
        }
    }

    It 'prices <Name> before selection and books only the winning increment' -ForEach @(
        @{Name='ordinary'; Parts='SPE_E3'; Size=46000; Whole=357.12d; Left=357.12d; W=118.92d; R=118.92d; Book=357.12d}
        @{Name='no mailbox'; Parts='SPE_E3'; Size=0; Whole=399.12d; Left=399.12d; W=76.92d; R=76.92d; Book=399.12d}
        @{Name='two suppliers'; Parts='SPE_E3,EMS'; Size=0; Whole=530.16d; Left=530.16d; W=76.92d; R=76.92d; Book=530.16d}
        @{Name='whole only'; Parts='SPE_E3,WIN10_VDA_E3'; Size=0; Claim='SPE_E3'; Paid=300d; Whole=580.56d; Left=481.44d; W=76.92d; R=0d; Book=280.56d}
        @{Name='winner flips'; Parts='SPE_E3,WIN10_VDA_E3'; Size=0; Claim='SPE_E3'; Paid=430d; Whole=580.56d; Left=611.44d; W=76.92d; R=0d; Book=181.44d}
        @{Name='supplier still removed'; Parts='SPE_E3,EMS'; Size=0; Claim='SPE_E3'; Paid=430d; Whole=530.16d; Left=484.12d; W=76.92d; R=76.92d; Book=100.16d}
        @{Name='protected real remainder'; Parts='SPE_E3,EMS'; Size=0; Claim='SPE_E3'; Paid=430d; Protected=$true; Whole=530.16d; Left=561.04d; W=76.92d; R=0d; Book=131.04d}
        @{Name='residual wins with P1'; Parts='SPE_E3,EMS'; Size=53000; Claim='SPE_E3'; Paid=430d; Whole=447.36d; Left=484.12d; W=159.72d; R=76.92d; Book=54.12d}
    ) {
        $s=New-GuestRoute -Skus ($Parts.Split(',')) -Size $Size
        $prior=@{}
        if ($Claim) {
            $tag=if ($Protected) {'NON_HUMAN_PREMIUM'} else {'FRONTLINE'}
            $prior[$tag]=@(@{Tag=$tag;Tier=2;Savings=$Paid;Metadata=@{FlaggedSkus=@($Claim);CaReplacement=[bool]$Protected}})
        }
        foreach ($text in $true,$false) {
            $s.Tenant.IncludeAssessmentText=$text
            $x=Get-GuestRoute $s $prior
            $x.WholeCost | Should -Be $W
            $x.ResidualCost | Should -Be $R
            $x.Whole | Should -Be $Whole
            $x.Residual | Should -Be $Left
            $x.ResidualWins | Should -Be ($Left -gt $Whole)
            $x.Prior | Should -Be ([decimal]$Paid)
            $x.Card.Savings | Should -Be $Book
            $x.Card.Tier | Should -Be 2
            $x.Card.Confidence | Should -Be Review
            $x.Card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
            $x.Card.ComplianceCost | Should -Be 0
            if ($text) { $x.Card.Metadata.CaReplacement | Should -Be ($Left -le $Whole -or $R -gt 0) }
        }
    }

    It 'tests <Amount> against <Mode> before restoring a full removal' -ForEach @(
        foreach ($mode in 'Inclusion','Unavailable','Role','Mixed') {
            foreach ($value in 76.91d,76.92d,76.93d) { @{Mode=$mode;Amount=$value} }
        }
    ) {
        $s=New-GuestRoute -Size 0 -Mode $(if ($Mode -eq 'Unavailable') { $Mode } else { 'Inclusion' })
        if ($Mode -in 'Role','Mixed') { $s.Ctx.MissingDataSources=@('EntraCARoles') }
        if ($Mode -eq 'Mixed') { $s.Ctx.MissingDataSources+='EntraCAGeneral' }
        $s.Ctx.AnnualCost=$Amount
        $expected=if ($Amount -gt 76.92d) {0.01d} elseif ($Mode -eq 'Inclusion') {$Amount} else {0d}
        $r=Invoke-B1CardSeat $s $guestRule
        $card=$r.Cards[0]
        $card.Tag | Should -BeExactly 'GUEST_REVIEW'
        $card.Savings | Should -Be $expected
        $card.Confidence | Should -Be Review
        $card.Tier | Should -Be $(if ($expected -eq $Amount) {1} else {2})
        if ($expected -eq $Amount) { $card.Metadata.FlaggedSkus | Should -Be @('SPE_E3') }
        else { $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty }
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $expected
    }

    It 'protects only a positive same-supplier 025 for <Case>' -ForEach @(
        foreach ($kind in 'Match','Spaces','Missing','False','String','OtherTag','Different','Zero','Absent','Unstamped','DisjointPaid') {
            @{Case=$kind}
        }
    ) {
        $s=if ($Case -eq 'DisjointPaid') { New-GuestRoute -Size 53000 -Skus SPE_E3,WIN10_VDA_E3 }
           else { New-GuestRoute -Size 53000 }
        $meta=@{CaReplacement=$true;FlaggedSkus=@('SPE_E3')}
        $prior=@{}
        $tag=if ($Case -eq 'OtherTag') { 'FRONTLINE' } else { 'NON_HUMAN_PREMIUM' }
        $amount=316.32d
        switch ($Case) {
            Spaces { $meta.FlaggedSkus=@(" SPE_E3$([char]0x200B)") }
            Missing { $meta.Remove('CaReplacement') }
            False { $meta.CaReplacement=$false }
            String { $meta.CaReplacement='True' }
            Different { $meta.FlaggedSkus=@('WIN10_VDA_E3') }
            DisjointPaid { $meta.FlaggedSkus=@('WIN10_VDA_E3'); $amount=181.44d }
            Unstamped { $meta.Remove('FlaggedSkus') }
            Zero { $amount=0d }
        }
        if ($Case -ne 'Absent') { $prior[$tag]=@(@{Tag=$tag;Tier=2;Savings=$amount;Metadata=$meta}) }
        # The identical second prior isolates the qualifying card from the
        # sum already booked. Neither a flag on a zero nor a disjoint stamp pays.
        if ($Case -in 'Different','Unstamped','Zero','Absent','DisjointPaid') {
            $prior.Other=@(@{Tag='Other';Tier=2;Savings=316.32d;Metadata=@{FlaggedSkus=@('SPE_E3')}})
        }
        foreach ($text in $true,$false) {
            $s.Tenant.IncludeAssessmentText=$text
            $x=Get-GuestRoute $s $prior
            $x.Prior | Should -Be $(if ($Case -eq 'DisjointPaid') {497.76d} else {316.32d})
            $match=$Case -in 'Match','Spaces'
            $x.Card.Savings | Should -Be $(if ($match) {0d} else {76.92d})
            $x.Protected | Should -Be $match
            $x.Retained | Should -Be (!$match)
            $x.Card.Tier | Should -Be 2
            $x.Card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        }
    }

    It 'reads the live price for <Price> and never restores an unpriced replacement' -ForEach @(
        @{Price=5.13d;Expected=372.48d},@{Price=5.126d;Expected=372.53d},@{Price=0d;Expected=0d},@{Price=$null;Expected=0d}
    ) {
        $s=New-GuestRoute
        $old=$script:catalog.MonthlyPrices.AAD_PREMIUM
        try {
            if ($null -eq $Price) { [void]$script:catalog.MonthlyPrices.Remove('AAD_PREMIUM') }
            else { $script:catalog.MonthlyPrices.AAD_PREMIUM=$Price }
            $r=Invoke-B1CardSeat $s $guestRule
            $r.Cards[0].Savings | Should -Be $Expected
            $r.Cards[0].Tier | Should -Be 2
            $r.Cards[0].Confidence | Should -Be Review
            if (!$Expected) { $r.Cards[0].Text | Should -Match 'no pricing|could not be priced' }
        } finally { $script:catalog.MonthlyPrices.AAD_PREMIUM=$old }
    }

    It 'keeps DLP on the winning route for a <Size> MB mailbox' -ForEach @(
        @{Size=46000;Expected=0d;Held=$true},@{Size=53000;Expected=316.32d;Held=$false}
    ) {
        $s=New-GuestRoute -Size $Size
        $s.Tenant.Remove('ComplianceData')
        $card=(Invoke-B1CardSeat $s $guestRule).Cards[0]
        $card.Savings | Should -Be $Expected
        $card.Tier | Should -Be 2
        $card.Confidence | Should -Be Review
        [bool]$card.Metadata.RemediationIneligible | Should -Be $Held
        $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        [bool]$card.Metadata.CaReplacement | Should -Be (!$Held)
    }
    It 'keeps the existing 025 at its direct boundary without inventing protection' {
        $s=New-B1CardSeat -Shared -Guest -Mode Inclusion
        $s.Ctx.MonthlyCost=13.31d
        $s.Ctx.AnnualCost=159.72d
        $rules=@(Import-Scenarios "$root/scenarios" | Where-Object Priority -in 25,125)
        $ordered=Invoke-B1CardSeat $s $rules
        $ordered.Cards.Tag | Should -Be @('NON_HUMAN_PREMIUM','GUEST_REVIEW')
        $first=$ordered.Cards[0]
        $first.Savings | Should -Be 76.92d
        [bool]$first.Metadata.CaReplacement | Should -BeFalse
        $ordered.Cards[1].Savings | Should -Be 0
        $ordered.Row.'Estimated Annual Savings (EUR)' | Should -Be 76.92d
        $local=Get-GuestRoute $s @{NON_HUMAN_PREMIUM=@($first)}
        $local.Protected | Should -BeFalse
        $local.Retained | Should -BeFalse
    }
    It 'keeps the right-sized guest without a second P1 when a shared conversion has no supplier' {
        $s=New-B1CardSeat -Shared -Guest -Mode Inclusion
        [void]$s.Ctx.EffectiveSkuSet.Remove('AAD_PREMIUM')
        $s.Tenant.UserLicenseOffTokensMap=@{sample=@{SPE_E3=@('AAD_PREMIUM')}}
        $s.Tenant.UserDisabledPlansMap.sample=@('AAD_PREMIUM')
        $rules=@(Import-Scenarios "$root/scenarios" | Where-Object Priority -in 25,125)
        $r=Invoke-B1CardSeat $s $rules
        $r.Cards.Savings | Should -Be @(393.24d,0d)
        [bool]$r.Cards[0].Metadata.CaReplacement | Should -BeFalse
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 393.24d
    }
    It 'preserves the telephone hold and the data-at-risk warning on an unmeasured guest' {
        $s=New-GuestRoute -Mode Unavailable -Size 53000 -Skus SPE_E5_CALLINGMINUTES,EXCHANGESTANDARD
        $c=(Invoke-B1CardSeat $s $guestRule).Cards[0]
        $c.Savings | Should -Be 0
        $c.Tier | Should -Be 2
        $c.Metadata.RemediationIneligible | Should -BeTrue
        $c.Metadata.TeamsPhoneBlockedSkus | Should -Contain SPE_E5_CALLINGMINUTES
        $c.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        $c.Text | Should -Match 'mailbox:'
        $c.Text | Should -Not -Match 'possible Entra ID'
    }
    It 'respects an independent <_> right on a retained product' -ForEach 'live','disabled','claimed' {
        $State=$_
        $old=$script:catalog.MonthlyPrices.EMS
        try {
            $script:catalog.MonthlyPrices.EMS=0d
            $added=$script:catalog.FreeSkuSet.Add('EMS')
            $s=New-GuestRoute -Skus SPE_E3,EMS
            $paid=Get-PaidSkuStack -Ctx $s.Ctx -Tenant $s.Tenant
            $paid | Should -Be @('SPE_E3')
            $prior=@{}
            if ($State -eq 'disabled') { $s.Tenant.UserLicenseOffTokensMap=@{sample=@{EMS=@('AAD_PREMIUM')}} }
            if ($State -eq 'claimed') { $prior.Other=@(@{Tag='Other';Tier=2;Savings=1d;Metadata=@{FlaggedSkus=@('EMS')}}) }
            $x=Get-GuestRoute $s $prior
            $x.Card.Savings | Should -Be $(if ($State -eq 'live') {434.04d} else {357.12d})
        } finally {
            $script:catalog.MonthlyPrices.EMS=$old
            if ($added) { [void]$script:catalog.FreeSkuSet.Remove('EMS') }
        }
    }
}
