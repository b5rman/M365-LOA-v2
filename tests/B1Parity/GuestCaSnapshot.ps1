# Child process only. Read the actual Evaluate locals without adding a product
# switch or a new metadata field. Compare public recommendations separately.
param($Tree,$Destination)
$ErrorActionPreference='Stop'
$env:LOA_RUNTIME_HOST=''
[threading.thread]::CurrentThread.CurrentCulture=[cultureinfo]::InvariantCulture
foreach ($module in 'Helpers','EntraCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay') {
    Import-Module "$Tree/modules/$module.psm1" -DisableNameChecking -Force
    if ((Get-Module $module).Path -ne [IO.Path]::GetFullPath("$Tree/modules/$module.psm1")) { throw "Wrong root $module" }
}
. "$PSScriptRoot/B1CardRoutes.ps1"
$script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
$script:catalog=Initialize-SkuData -ScriptRoot $Tree
$rules=@(Import-Scenarios "$Tree/scenarios" | Where-Object Priority -in 25,125)
if ($rules.Count -ne 2) { throw 'Missing producer' }

# Evaluate is bound to the importing engine. Dot-source in its session
# state so a local value cannot vanish at the module boundary.
$readLocal = {
    param($Rule,$Seat,$Earlier)
    $cards=@(. $Rule.Evaluate $Seat.Ctx $Earlier $Seat.Tenant | Where-Object { $null -ne $_ })
    if ($Rule.Priority -eq 25) {
        return @{
            Cards=$cards; Source=$srcBundlesCa025; Survives=$survivesCa025; DefenderSurvives=$survivesMdo025
            Confirmed=$netMeasured025; Precaution=$netPrecaution025; Monthly=$compAddon025
            P1=$p1Price025; Base=$exo2Price; Inclusion=$openInclusion025; Booked=$nhSavingsAnnual
        }
    }
    @{
        Original=@{Cards=$cards; Measured=$hasCA; Whole=$wholeViewCaLeg125; Residual=$guestCaNeedsReplacement125}
        Possible=[bool]$guestMayNeedP1125
        Suppliers=@($guestP1SupplierSkus125 | Where-Object { $_ })
        Eligible=@($guestPossibleP1Suppliers125 | Where-Object { $_ })
    }
}

$observed=[ordered]@{}
$internal=[ordered]@{}
$public=[ordered]@{}
foreach ($profile in 'Standard','Secure') {
    foreach ($case in 'Inclusion','Exclusion','Blanket','Independent','Confirmed','Unavailable','Clear','RoleIn','RoleOut',
        'RoleBlanket','Mixed','ListRole','Partial','PartialMatch','Display','Legacy','Risk','NoMail','NoSupplier','P2',
        'Alias','DisabledPlan','NoMap','DisabledWithP2','RoomOnly','Covered','Invited','Earlier','Free','Disabled','Room','Member',
        'Governance','GovernanceE5','GovernanceP2','GovernanceConfirmed','SameOff','SameLive','P2off','NonPaid','RoomPlus','Unpriced',
        'Shared','SharedRole','SharedMixed','SharedList','SharedExclusion','SharedSurvivor','SharedMdo','SharedBoundary') {
        $mode=if ($case -in 'Inclusion','Exclusion','Blanket','Independent','Confirmed','Unavailable','Clear') { $case }
              elseif ($case -in 'SharedList','ListRole','SharedMixed') { 'Unavailable' }
              elseif ($case -eq 'SharedExclusion') { 'Exclusion' }
              elseif ($case -eq 'GovernanceConfirmed') { 'Confirmed' }
              else { 'Inclusion' }
        $parts=switch ($case) {
            { $_ -in 'Governance','GovernanceConfirmed' } { 'ENTRA_ID_GOVERNANCE_P2' }
            GovernanceE5 { 'ENTRA_ID_GOVERNANCE_P2','SPE_E5' }
            GovernanceP2 { 'ENTRA_ID_GOVERNANCE_P2','AAD_PREMIUM_P2' }
            { $_ -in 'SameOff','SameLive' } { 'SPE_E3','EMS' }
            P2off { 'AAD_PREMIUM_P2' }
            NonPaid { 'M365_E5_SUITE_COMPONENTS','EXCHANGESTANDARD' }
            RoomPlus { 'Microsoft_Teams_Rooms_Pro','SPE_E3' }
            Unpriced { 'SPE_E5_CALLINGMINUTES','EXCHANGESTANDARD' }
            'P2' { 'AAD_PREMIUM_P2' }
            'Alias' { 'Microsoft_365_E3_(no_Teams)' }
            'NoSupplier' { 'EXCHANGESTANDARD' }
            'RoomOnly' { 'Microsoft_Teams_Rooms_Pro' }
            'Room' { 'Microsoft_Teams_Rooms_Pro' }
            'Free' { 'TEAMS_EXPLORATORY' }
            'DisabledWithP2' { 'SPE_E3','AAD_PREMIUM_P2' }
            'SharedMdo' { 'SPE_E5' }
            'SharedSurvivor' { 'SPE_E3','EMS' }
            default { 'SPE_E3' }
        }
        $shared=$case.StartsWith('Shared')
        $prior=@{}
        $old=$catalog.MonthlyPrices.EMS
        try {
            if ($case -eq 'SharedSurvivor') { $catalog.MonthlyPrices.EMS=0d }
            $s=New-B1CardSeat -Mode $mode -Skus $parts -Shared:$shared -Guest:($case -ne 'Member') -Risk:($case -eq 'Risk')
            $c=$s.Ctx
            $t=$s.Tenant
            $t.OutputProfile=$profile
            $t.IncludeAssessmentText=$profile -eq 'Standard'
            $t.AdminRolesComplete=$true
            if ($case -in 'RoleIn','RoleOut','RoleBlanket','Partial','PartialMatch') {
                $all=[Collections.Generic.HashSet[string]]::new([string[]]@($c.UPN))
                $none=[Collections.Generic.HashSet[string]]::new()
                $p=@{Name='Scope';IncludedUpns=$all;ExcludedUpns=$none}
                $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$true}
                if ($case -like 'Role*') {
                    if ($case -eq 'RoleIn') { $p.IncludedUpns=$none; $p.IncludeRolesIncomplete=$true }
                    else { $p.ExcludeRolesIncomplete=$true }
                    if ($case -eq 'RoleBlanket') { $data.CaPoliciesIncludeAll=@($p) }
                    else { $data.CaPoliciesScoped=@($p) }
                } else {
                    $t.CaDataLoaded=$data.CaDataLoaded=$false
                    $data.CaPoliciesSkipped=1
                    if ($case -eq 'Partial') { $p.IncludedUpns=$none }
                    $data.CaPoliciesScoped=@($p)
                }
                $map=Get-LoaCaScopeEvidence $data $all $all
                $c.CaPolicies=$map.General[$c.UPN]
                $c.MatchedScopedCaPolicy=[bool]$map.ScopedGeneral[$c.UPN]
                $c.CaScopeEvidence=$map.Evidence[$c.UPN]
                $c.MissingDataSources=@($c.CaScopeEvidence.Markers)
                if ($map.UnknownGeneral[$c.UPN]) { $c.MissingDataSources+='EntraCARoles' }
                if (!$t.CaDataLoaded) { $c.MissingDataSources+='EntraCA' }
            }
            switch ($case) {
                { $_ -in 'Mixed','SharedRole','SharedMixed','ListRole' } { $c.MissingDataSources+='EntraCARoles' }
                Display { $c.MissingDataSources=@('EntraCAScopedGeneral','EntraCAGeneralOther') }
                Legacy { $c.CaScopeEvidence=$null; $t.Remove('CaDataLoaded') }
                NoMail { $c.MailboxType='None'; $c.MailboxSizeMB=0 }
                DisabledPlan { [void]$c.EffectiveSkuSet.Remove('AAD_PREMIUM') }
                P2off {
                    [void]$c.EffectiveSkuSet.Remove('AAD_PREMIUM_P2')
                    $t.UserLicenseOffTokensMap=@{ $c.UPN=@{AAD_PREMIUM_P2=@('AAD_PREMIUM_P2')} }
                }
                SameOff { $t.UserLicenseOffTokensMap=@{ $c.UPN=@{SPE_E3=@('AAD_PREMIUM')} } }
                NoMap { $c.EffectiveSkuSet=$null }
                DisabledWithP2 { $t.UserLicenseOffTokensMap=@{ $c.UPN=@{SPE_E3=@('AAD_PREMIUM')} } }
                Covered { $t.B2bGuestsCovered=$true }
                Invited { $c.IsB2BInvitedGuest=$true; $t.Remove('B2bGuestsCovered') }
                Earlier { $prior.Prior=@(@{Tier=1;Savings=1d}) }
                Disabled { $c.IsAccountEnabled=$false; $prior.DISABLED_ACCOUNT=@(@{Tier=1;Savings=$c.AnnualCost}) }
                Room { $c.IsRoomOrEquipment=$true }
                SharedMdo { $t.MdoCoverageChecked=$false }
                SharedBoundary { $c.MonthlyCost=6.9d+6.41d; $c.AnnualCost=159.72d }
            }
            $c.MissingDataSourcesStr=if ($case -eq 'Display') { 'EntraCAGeneral' } else { $c.MissingDataSources -join '; ' }
            $rule=$rules | Where-Object Priority -eq $(if ($shared) {25} else {125})
            $local=& (Get-Module ScenarioEngine) $readLocal $rule $s $prior
            $id="$profile/$case"
            if ($shared) {
                if ($local.Cards.Count -ne 1 -or $null -eq $local.Monthly) { throw "025 unreachable $id count=$($local.Cards.Count) monthly=$($local.Monthly)" }
                $observed[$id]=$local
                $observed[$id].Final=@((Invoke-B1CardSeat $s @($rule)).Cards)
            } else {
                $observed[$id]=$local.Original
                # A single-rule engine has no seeded prior. Leave the two
                # synthetic prior cases to the raw and ordered-route checks.
                if (!$prior.Count) {
                    $public[$id]=@((Invoke-B1CardSeat $s @($rule)).Cards)
                }
                $internal[$id]=@{Possible=$local.Possible;Suppliers=$local.Suppliers;Eligible=$local.Eligible}
            }
        } finally { $catalog.MonthlyPrices.EMS=$old }
    }
}
@{Original=$observed;Preflight=$internal;Public=$public} | ConvertTo-Json -Depth 40 -WarningAction Stop | Set-Content -LiteralPath $Destination
