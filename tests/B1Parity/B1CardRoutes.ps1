# Synthetic seats. Use the same legacy fields in the baseline process.
. "$PSScriptRoot/Seats.ps1"

function New-B1CardSeat {
    param([string]$Mode='Inclusion',[string[]]$Skus=@('SPE_E3'),[switch]$Shared,[switch]$Guest,
        [int]$Size=53000,[switch]$Risk,[switch]$MailOnly,[switch]$Hold)
    $seat=New-B1Seat -Skus $Skus -Upn sample -MailboxMb $Size -Shared:$Shared -Hold:$Hold -MailOnly:$MailOnly
    $c=$seat.Ctx
    if ($Guest) { $c.IsGuest=$true; $c.IsGuestWithLicense=$true; $c.UserType='Guest' }
    $seat.Tenant.CaDataLoaded=$Mode -ne 'Unavailable'
    $all=[Collections.Generic.HashSet[string]]::new([string[]]@('sample'))
    $empty=[Collections.Generic.HashSet[string]]::new()
    $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$seat.Tenant.CaDataLoaded
        GroupReadEvidence=@{group=@{Complete=$false;Members=$empty}}}
    $kind=if ($Risk) { 'Risk' } else { 'Ca' }
    $scoped=$kind+'PoliciesScoped'
    $policy=@{Name='Measured';PolicyKey='scope';IncludedUpns=$all;ExcludedUpns=$empty;ScopedTarget=$true}
    if ($Mode -in 'Inclusion','Independent') { $policy.IncludedUpns=$empty; $policy.IncludeGroups=@('group') }
    if ($Mode -in 'Exclusion','Blanket') { $policy.ExcludeGroups=@('group') }
    if ($Mode -eq 'Blanket') { $policy.ScopedTarget=$false; $data[$kind+'PoliciesIncludeAll']=@($policy) }
    elseif ($Mode -notin 'Unavailable','Clear') { $data[$scoped]=@($policy) }
    if ($Mode -eq 'Independent') {
        $data[$kind+'PoliciesIncludeAll']=@(@{Name='Other';PolicyKey='other';ExcludedUpns=$empty})
    }
    if ($Mode -eq 'Unavailable') { $c.MissingDataSources=@('EntraCA') }
    if ($c.PSObject.Properties['CaScopeEvidence']) {
        $mapped=Get-LoaCaScopeEvidence $data $all $empty
        $c.CaPolicies=$mapped.General.sample
        $c.RiskPolicies=$mapped.Risk.sample
        $c.MatchedScopedCaPolicy=[bool]$mapped.ScopedGeneral.sample
        $c.MatchedScopedRiskPolicy=[bool]$mapped.ScopedRisk.sample
        $c.CaScopeEvidence=$mapped.Evidence.sample
        $c.MissingDataSources=@($c.MissingDataSources)+$c.CaScopeEvidence.Markers
    } elseif ($Mode -in 'Confirmed','Independent','Blanket','Exclusion') {
        # Only the frozen baseline lacks the mapper. C4 assertions always use it.
        $label=if ($Mode -eq 'Independent') { 'Other' } else { 'Measured' }
        $matched=$Mode -in 'Confirmed','Exclusion'
        if ($Risk) {
            $c.RiskPolicies=$label
            $c.MatchedScopedRiskPolicy=$matched
        } else {
            $c.CaPolicies=$label
            $c.MatchedScopedCaPolicy=$matched
        }
    }
    $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
    $seat
}

function Invoke-B1CardSeat($Seat,$Rules=$script:rules) {
    Reset-ScenarioErrorTotal
    $cards=@(Invoke-Scenarios -Scenarios $Rules -Context $Seat.Ctx -TenantContext $Seat.Tenant)
    if (Get-ScenarioErrorTotal) { throw 'Scenario failed' }
    $row=Build-UserRow -Context $Seat.Ctx -Recommendations $cards -PrimaryCategory (Get-PrimaryCategory -Results $cards) -SkuInventoryData $Seat.Inventory
    @{Cards=$cards; Row=$row}
}

function New-B1RouteControl($Key,$Mode) {
    $spec=@{
        '050'=@{Skus='SPE_E3';Size=10}
        '080'=@{Skus='SPE_E3';Size=100}
        '110'=@{Skus='EXCHANGESTANDARD';Size=46000}
        '125'=@{Skus='SPE_E3';Size=46000;Guest=$true}
        '200'=@{Skus='AAD_PREMIUM_P2';Risk=$true}
        '255'=@{Skus='SPE_E3';Size=46000}
        '256'=@{Skus='Microsoft_365_E3_(no_Teams)';MailOnly=$true}
        '260'=@{Skus='SPB';Size=10}
    }[$Key]
    $seat=New-B1CardSeat -Mode $Mode @spec
    $c=$seat.Ctx
    if ($Key -eq '110') {
        $c.MdoCoverageNonBuiltIn=$true
        $c.MdoSharedDomainOk=$true
        $c.MdoPolicyCoverage='Target'
    }
    if ($Key -eq '260') { $c.TeamsUsesDesktop=$true }
    Set-B1Activity $seat $Key
    $seat
}

# Change only workload observations on the neutral seat. Never touch mapped scope.
function Set-B1Activity($Seat,$Key) {
    $c=$seat.Ctx
    switch ($Key) {
        '050' {
            $c.HasAnyActivity=$false
            $c.DaysSinceSignIn=8
            $c.EmailSend=$c.EmailRead=$c.EmailReceive=$c.EmailTotal=0
            $c.TeamsTotal=$c.TeamsPrivateMsg=$c.TeamsMeetingsOrganized=$c.TeamsChatMsg=$c.TeamsCalls=0
            $c.UsesWeb=$false
            $c.Teams=$null
            $c.Email=[pscustomobject]@{'Send Count'=0;'Receive Count'=0;'Read Count'=0;'Meeting Created Count'=0;'Meeting Interacted Count'=0}
        }
        '080' {
            $c.TeamsUsesWeb=$true
            $c.ODStorageMB=0
            $c.ODUsedBytes=0
            $c.ArchiveSizeMB=0
        }
    }
}
