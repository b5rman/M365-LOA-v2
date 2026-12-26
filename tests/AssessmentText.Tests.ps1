using module ../modules/Classes.psm1
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $examples = Get-Content "$PSScriptRoot/fixtures/AssessmentExamples.json" -Raw | ConvertFrom-Json -AsHashtable
}
Describe 'Evidence from real scenario evaluations' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/Helpers.psm1" -DisableNameChecking
        $catalog=Initialize-SkuData -ScriptRoot "$PSScriptRoot/.."
        function Get-ScenarioPresentation($id,$fields,[switch]$WithoutExchange) {
            $tenant=@{
                SkuData=$catalog; AvailableData=[string[]]@('SignInData','ActivityData','ActivationsData','M365AppUsageData','CopilotData','TeamsDeviceData')
                ManagedDevicesLoaded=$true; BusinessFamilyProvisioned=0
                ReportPeriod='D90'; UserDisabledPlansMap=@{}; Lookups=@{Activations=@{}}
                ComplianceData=@{Loaded=$true;DlpPoliciesLoaded=$true;DlpReadState='Complete';DlpPolicies=@();DlpPolicyCount=0;DlpUserScope=@{};DlpSenderGroups=@{}}
            }
            if ($WithoutExchange) { $tenant.ExoConnected=$false }
            $ctx=[UserContext]@{UPN='fixture';IsLicensed=$true;IsAccountEnabled=$true;SkuList=@('SPE_E3');AnnualCost=400
                MailboxSizeMB=500;CaPolicies='';MdoPolicyCoverage='';HasAnyActivity=$true;UsesWeb=$true;TeamsUsesWeb=$true
                M365App=[pscustomobject]@{};ActiveUser=[pscustomobject]@{}}
            $ctx.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
            foreach ($key in $fields.Keys) { $ctx.$key=$fields[$key] }
            $definition=& (Get-ChildItem "$PSScriptRoot/../scenarios/$id-*.ps1")[0].FullName
            $rec=@(& $definition.Evaluate $ctx @{} $tenant)[0]
            $rec | Should -Not -BeNullOrEmpty
            if (!$rec.Tag) { $rec.Tag=$definition.Tag }
            $row=[pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=$rec.Savings;'Estimated Compliance Cost (EUR)'=0}
            New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec) -ReportPeriod D90
        }
    }
    It 'C3 retains the <_> charge without claiming a confirmed exclusion or policy match' -ForEach 'General','Risk','Combined','Unlicensed' {
        Import-Module "$PSScriptRoot/../modules/EntraCollection.psm1" -DisableNameChecking
        $users=[Collections.Generic.HashSet[string]]::new()
        [void]$users.Add('fixture')
        $policy=@{Name='Unverified label';IncludedUpns=$users;ExcludedUpns=[Collections.Generic.HashSet[string]]::new();ExcludeGroups=@('group')}
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$true;GroupReadEvidence=@{group=@{Complete=$false}}}
        $key=if ($_ -eq 'Risk') {'RiskPoliciesScoped'} else {'CaPoliciesScoped'}
        $data[$key]=@($policy)
        $mapped=Get-LoaCaScopeEvidence $data $users $policy.ExcludedUpns
        $ctx=[UserContext]@{UPN='fixture';IsLicensed=($_ -ne 'Unlicensed');IsAccountEnabled=$true;MailboxType='UserMailbox'
            CaScopeEvidence=$mapped.Evidence.fixture;CaPolicies=$mapped.General.fixture;RiskPolicies=$mapped.Risk.fixture
            MatchedScopedCaPolicy=[bool]$mapped.ScopedGeneral.fixture;MatchedScopedRiskPolicy=[bool]$mapped.ScopedRisk.fixture}
        if ($ctx.IsLicensed) { $ctx.SkuList=@('EXCHANGESTANDARD') }
        if ($_ -eq 'Combined') { $ctx.MdoPolicyCoverage='SafeLinks';$ctx.MdoCoverageNonBuiltIn=$true }
        $ctx.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
        $def=& "$PSScriptRoot/../scenarios/110-ComplianceGaps.ps1"
        $rec=@(& $def.Evaluate $ctx @{} @{SkuData=$catalog;IncludeAssessmentText=$true;UserDisabledPlansMap=@{}})[0]
        $cost=@{General=76.92d;Risk=109.68d;Combined=97.68d;Unlicensed=0d}[$_]
        $rec.ComplianceCost | Should -Be $cost
        $rec.Confidence | Should -Be Review
        $row=[pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=$cost}
        $copy=New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec)
        foreach ($text in $rec.Text,$copy.Summary,$copy.Details) {
            $text | Should -Match 'could not confirm.*exclu'
            $text | Should -Not -Match 'targeted by|Unverified label|audit found|0 Conditional Access'
            if ($_ -eq 'Combined') { $text | Should -Match 'Defender' }
        }
    }

    It 'C3 gives one scope caveat in a combined summary and keeps it with each detail' {
        $note='The audit could not confirm whether this account is excluded through its role.'
        $ctx=[UserContext]@{CaScopeEvidence=@{Source='Mapped';General=@{Note=$note}}}
        $findings=@(foreach ($tag in 'CA_COMPLIANCE','NEVER_ACTIVATED') {
            @{Tag=$tag;ScopeNote=$note;Summary="$tag. $note";Detail="$tag. $note";Variant=@{};Supported=$true;Warnings=@();Rank=0}
        })
        $copy=Get-LoaAccountText -Findings $findings -Row ([pscustomobject]@{}) -Context $ctx
        ([regex]::Matches($copy.Summary,[regex]::Escape($note))).Count | Should -Be 1
        $copy.Details.Count | Should -Be 2
        foreach ($detail in $copy.Details) { $detail | Should -Match ([regex]::Escape($note)) }
    }

    It 'Defender-only advice keeps mail protection for <Role> on <State>' -ForEach @(
        foreach ($role in 'High','OpenHigh','LowWithOpenHigh','Ordinary') {
            foreach ($state in 'Licensed','Unlicensed','Blocked','Booked','Unentitled') {
                @{Role=$role; State=$state}
            }
        }
    ) {
        $ctx = [UserContext]@{
            IsLicensed=($State -notin 'Unlicensed','Blocked'); IsAccountEnabled=($State -ne 'Blocked')
            IsAdmin=($Role -in 'High','LowWithOpenHigh'); IsLowPrivAdmin=($Role -eq 'LowWithOpenHigh')
            MailboxType='UserMailbox'; MdoPolicyCoverage='SafeLinks'; MdoCoverageNonBuiltIn=$true
        }
        if ($ctx.IsLicensed) { $ctx.SkuList=@('EXCHANGESTANDARD') }
        if ($State -eq 'Unentitled') { $ctx.SkuList=@('O365_BUSINESS') }
        if ($Role -like '*OpenHigh') { $ctx.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') }
        $ctx.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
        $prior = if ($State -eq 'Booked') { @{DORMANT_ADMIN=@(@{Savings=42d})} } else { @{} }
        $def = & "$PSScriptRoot/../scenarios/110-ComplianceGaps.ps1"
        $rec = @(& $def.Evaluate $ctx $prior @{SkuData=$catalog;IncludeAssessmentText=$true;UserDisabledPlansMap=@{}})[0]
        $rec.Tag | Should -Be 'MDO_COMPLIANCE'
        $cost = if ($State -eq 'Licensed') { 20.76d } else { 0d }
        $rec.ComplianceCost | Should -Be $cost
        if ($State -eq 'Unentitled') { $rec.Text | Should -Match 'mailbox itself is therefore unlicensed' }
        if ($State -eq 'Blocked') { $rec.Text | Should -Match 'keeps filtering' }
        if ($Role -eq 'Ordinary') {
            $rec.Text | Should -Match 'excluding'
            return
        }
        $row = [pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=$cost}
        $copy = New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec)
        foreach ($text in $rec.Text,$copy.Summary,$copy.Details) {
            $text | Should -Match 'mail protection'
            $text | Should -Not -Match 'exclud(ing|e this)|policy exception|removing the account|sign-in protection|pending review'
            if ($State -eq 'Booked') { $text | Should -Match 'savings estimate already includes license removal' }
        }
        if ($State -eq 'Booked') { $copy.Summary | Should -Match '20\.76' }
    }

    It '278 privilege guard does not infer a role from a zero Review alone (<_>)' -ForEach @('None','Low','OpenLow') {
        $ctx = [UserContext]@{ IsLicensed=$true; IsAccountEnabled=$true; IsAdmin=($_ -eq 'Low')
            IsLowPrivAdmin=($_ -eq 'Low'); SkuList=@('OFFICESUBSCRIPTION','EXCHANGESTANDARD') }
        if ($_ -eq 'OpenLow') { $ctx.MissingDataSources=@('AdminRoles') }
        $rec = [Recommendation]@{Tag='BUNDLE_OPPORTUNITY'; Confidence='Review'; Savings=0; Text='Review consolidation.'}
        $row = [pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
        $copy = New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec)
        $copy.Summary | Should -Match 'Business Standard.*mail and Office'
        $copy.Summary | Should -Not -Match 'privilege|administrative responsibilities'
    }

    It '278 privilege guard explains the excluded cost beside a booked removal for <_>' -ForEach @('High','OpenHigh') {
        $ctx = [UserContext]@{ IsLicensed=$true; IsAccountEnabled=$true; IsAdmin=($_ -eq 'High')
            SkuList=@('EXCHANGESTANDARD'); CaPolicies='Policy A'; AnnualCost=42d }
        if (!$ctx.IsAdmin) { $ctx.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') }
        $ctx.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
        $def = & "$PSScriptRoot/../scenarios/110-ComplianceGaps.ps1"
        $tenant=@{SkuData=$catalog;IncludeAssessmentText=$true;UserDisabledPlansMap=@{}}
        $rec = @(& $def.Evaluate $ctx @{DORMANT_ADMIN=@(@{Savings=42d})} $tenant)[0]
        $rec.ComplianceCost | Should -Be 0
        $rec.Metadata.Presentation.ExcludedCost | Should -Be 76.92d
        $row = [pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
        $copy = New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec)
        $copy.Summary | Should -Match '76\.92'
        $copy.Summary | Should -Match 'savings estimate already includes license removal'
        $copy.Summary | Should -Not -Match 'pending review'
        $copy.Details | Should -Match 'sign-in protection'
    }

    It '271 keeps policy protection in the supporting findings for <_>' -ForEach @('High','OpenHigh','LowWithOpenHigh','Ordinary') {
        $fields = @{ LastSignIn='2026-11-01'; SkuList=@('OFFICESUBSCRIPTION','EXCHANGESTANDARD')
            IsAdmin=($_ -in 'High','LowWithOpenHigh'); IsLowPrivAdmin=($_ -eq 'LowWithOpenHigh')
            CaPolicies='Policy A'; MdoPolicyCoverage='SafeLinks; SafeAttachments'; MdoCoverageNonBuiltIn=$true }
        if ($_ -in 'OpenHigh','LowWithOpenHigh') { $fields.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') }
        $copy = Get-ScenarioPresentation 271 $fields
        if ($_ -eq 'Ordinary') {
            $copy.Details | Should -Match 'add via EMS or scope-exclude'
        } else {
            $copy.Details | Should -Not -Match 'exclud|exception|rescope'
            $copy.Details | Should -Match '1 Conditional Access policy requires.*Entra ID P1'
            $copy.Details | Should -Match '2 Defender for Office 365 policies require.*Plan 1'
        }
    }

    It '278 privilege guard distinguishes <_> in the rendered finding' -ForEach @('High','OpenHigh') {
        $ctx = [UserContext]@{ IsLicensed=$true; IsAccountEnabled=$true; IsAdmin=($_ -eq 'High')
            SkuList=@('OFFICESUBSCRIPTION','EXCHANGESTANDARD'); AnnualCost=236.04d }
        if (!$ctx.IsAdmin) { $ctx.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') }
        $def = & "$PSScriptRoot/../scenarios/278-BundleOpportunity.ps1"
        $rec = @(& $def.Evaluate $ctx @{} @{TenantFamily='Business';BusinessFamilyConsumed=10;BusinessFamilyProvisioned=10;SkuData=$catalog})[0]
        $row = [pscustomobject]@{Assessment=$rec.Text;'All Tags'=$rec.Tag;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
        $copy = New-LoaAssessmentPresentation -Context $ctx -Row $row -Recommendations @($rec)
        foreach ($text in $copy.Summary,$copy.Details) {
            $text | Should -Match 'Business Standard'
            if ($ctx.IsAdmin) {
                $text | Should -Match 'responsibilities'
                $text | Should -Not -Match 'ruled out|could not|unconfirmed'
            } else { $text | Should -Match 'could not rule out|unconfirmed' }
        }
    }

    It '278 privilege guard protects <_> in reviewed CA advice' -ForEach @('High','OpenHigh') {
        $fields = @{ IsAdmin=($_ -eq 'High'); CaPolicies='Policy A'; IsLicensed=$false; SkuList=@() }
        if (!$fields.IsAdmin) { $fields.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') }
        $copy = Get-ScenarioPresentation 110 $fields
        $copy.Summary | Should -Match 'sign-in protection'
        $copy.Summary | Should -Not -Match 'exception|exclud'
    }

    It 'keeps the hold uncertainty emitted by scenario <id> when Exchange was unread' -ForEach @(
        @{id='010';fields=@{IsAccountEnabled=$false}}
        @{id='025';fields=@{IsSharedMailbox=$true}}
        @{id='050';fields=@{HasAnyActivity=$false;UsesWeb=$false;TeamsUsesWeb=$false;M365App=$null}}
        @{id='080';fields=@{HasArchiveMailbox=$true;ArchiveSizeMB=250}}
        @{id='081';fields=@{SkuList=@('STANDARDPACK');EmailTotal=25;EmailReceive=25}}
        @{id='120';fields=@{SkuList=@('EXCHANGEENTERPRISE');Mailbox=[pscustomobject]@{};Email=[pscustomobject]@{};EmailTotal=25;MailboxHasArchive='False'}}
        @{id='125';fields=@{IsGuest=$true;IsB2BInvitedGuest=$true;MailboxType='UserMailbox';EmailTotal=25;HasAnyActivity=$false}}
        @{id='130';fields=@{EmailApp=[pscustomobject]@{'IMAP4 App'='True'};EmailClientsStr='IMAP4';EmailTotal=25;EmailReceive=25}}
        @{id='160';fields=@{SkuList=@('EXCHANGESTANDARD');IsRoomOrEquipment=$true;SignInDataLoaded=$true;AccountCreatedDate='2025-01-01'}}
        @{id='190';fields=@{SkuList=@('ENTERPRISEPACK');EmailTotal=25;MailboxHasArchive='False'}}
        @{id='210';fields=@{SkuList=@('EXCHANGEARCHIVE_ADDON','EXCHANGESTANDARD');HasExchangeEntitlement=$true;ArchiveStatus='None';MailboxHasArchive='False';MissingDataSources=@()}}
        @{id='255';fields=@{}}
        @{id='256';fields=@{EmailTotal=25;UsesWeb=$false;TeamsUsesWeb=$false}}
        @{id='260';fields=@{SkuList=@('SPB')}}
        @{id='265';fields=@{SkuList=@('SPE_F1');MailboxSizeMB=0}}
        @{id='275';fields=@{SkuList=@('EXCHANGESTANDARD');HasAnyActivity=$false}}
    ) {
        $result=Get-ScenarioPresentation $id $fields -WithoutExchange
        $result.Details | Should -Match 'hold'
        $result.Summary | Should -Match 'hold.*retention.*could not be verified'
        if ($id -in '120','125','190','255','256','260','275') {
            $result.Summary | Should -Match 'archive status could not be verified'
            $result.Summary | Should -Not -Match 'No active archive'
        }
        $result.Summary | Should -Not -MatchExactly '\. (?:an Exchange Online plan|the proposed plan) '
    }
    It 'keeps the 020 archive disclosure even when the usage report shows no archive on <_>' -ForEach 'SPE_E3','SPE_E5' {
        $result=Get-ScenarioPresentation '020' @{IsSharedMailbox=$true;MailboxHasArchive='False';SkuList=@($_)}
        if ($_ -eq 'SPE_E5') { $result.Summary | Should -Match 'Defer.*phone service' }
        $result.Details | Should -Match 'archive status could not be verified'
        $result.Summary | Should -Match 'archive status could not be verified'
        $result.Summary | Should -Not -Match 'No active archive'
    }
    It 'keeps a measured negative distinct from the 020 archive warning' {
        $result=Get-ScenarioPresentation '020' @{IsSharedMailbox=$true;ArchiveStatus='None';MailboxHasArchive='False'}
        $result.Summary | Should -Match 'No active archive'
        $result.Summary | Should -Not -Match 'archive status could not be verified'
    }
    It 'keeps the 010 archive size gap and any missing entitlement evidence for a shared mailbox (<_>)' -ForEach @($true,$false) {
        $shared=$_
        $result=Get-ScenarioPresentation '010' @{IsAccountEnabled=$false;HasArchiveMailbox=$true;ArchiveStatus='Active';IsSharedMailbox=$shared;SkuList=@('UNKNOWN')}
        $result.Details | Should -Match 'used size was not measured'
        $result.Summary | Should -Match 'archive size was not measured'
        if ($shared) { $result.Summary | Should -Match 'archive coverage could not be verified' }
    }
}

Describe 'Assessment text contract' {
    It 'keeps the original clause owners when normalizing multiple review clauses' {
        $layout=@{Owners=@{0=1;1=2};Parts=@('Confirm future needs.','Preserve administrator access and any mailbox used for alerts.')}
        $row=[pscustomobject]@{'All Tags'='A;B';'Assessment Summary'=($layout.Parts -join ' ');'Assessment Details'='First. | Second.'}
        Set-LoaReviewedEvidence $row D90 @{} -ReviewLayout $layout
        $layout.Parts -join ' '|Should -BeExactly $row.'Assessment Summary'
        $layout.Parts[0]|Should -BeExactly 'Consider whether upcoming work requires Teams.'
        $layout.Parts[1]|Should -BeExactly 'Administrator access and any mailbox used for alerts may still be needed.'
        $review=Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Scope Local -DisableNameChecking -PassThru
        $account=@{AccountKey='test';Findings=@(
            @{DisplayOrdinal=2;OccurrenceKey='admin'}
            @{DisplayOrdinal=1;OccurrenceKey='teams'}
        )}
        $slots=& $review {param($a,$r,$l) New-ReviewSlots $a $r $l} $account $row $layout
        $slots.Clauses.Count|Should -Be 2
        $slots.Clauses[0].Dependencies|Should -BeExactly @('teams')
        $slots.Clauses[1].Dependencies|Should -BeExactly @('admin')
    }
    It 'keeps deferrals, coverage conditions and report gaps beside the estimate even in a long summary' {
        $summary=('Several independent findings apply to this account. ' * 10) +
            'Defer the move to Office 365 E1. Verify how phone service and Teams access would continue. Verify coverage first. The Copilot usage report was unavailable. The annual estimate is €153.'
        $row=[pscustomobject]@{'Assessment Summary'=$summary;'Assessment Details'='First. | Second.';'All Tags'='E3_TO_E1; COPILOT_WATCHLIST'}
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Match 'Defer the move.*Verify how phone.*Verify coverage first.*report was unavailable.*€153'
        $row.'Assessment Details' | Should -Be 'First. | Second.'
    }
    It 'limits the no-activity claim to measured workloads when the Apps report was unavailable' {
        $p=New-WordingExample @{Tags=@('NO_ACTIVITY');Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata=@{}
        $p.Evidence=New-LoaPresentationEvidence @{} @{AvailableData=@('ActivityData')}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'app usage.*(unavailable|unmeasured|not collected)'
        $summary | Should -Match 'email.*Teams.*OneDrive.*SharePoint'
        $summary | Should -Not -Match 'No Microsoft 365 workload activity'
        $p.Evidence.Apps=$true
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'No Microsoft 365 workload activity'
    }
    It 'keeps the explicit hold disclosure for <tag> even without a presentation flag' -ForEach @(
        @{tag='FRONTLINE_RESCUE';note='Hold status could not be verified this run.'}
        @{tag='LEGACY_SERVICE';note='Hold and auto-expanding archive state could not be verified this run.'}
        @{tag='DISABLED_ACCOUNT';note='Hold status could not be checked.'}
        @{tag='E3_TO_E1';note='Hold and archive state could not be verified this run.'}
        @{tag='EXO_ONLY_DOWNGRADE';note='Hold, retention and archive status could not be verified.'}
        @{tag='F3_TO_F1';note='Hold status and mailbox use could not be checked.'}
        @{tag='GUEST_REVIEW';note="The audit could not verify the mailbox's hold or archive state."}
        @{tag='EXO_SHELFWARE';note='Hold status and any additional archive state could not be verified.'}
        @{tag='NON_HUMAN_PREMIUM';note="The mailbox's hold state could not be verified."}
        @{tag='SHARED_MBX_CANDIDATE';note='Its hold state cannot be read from Microsoft 365.'}
    ) {
        $p=New-WordingExample @{Tags=@($tag);Context=@{};Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text=$note
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*retention.*could not be verified'
        if ($tag -eq 'LEGACY_SERVICE') { $result.Summary | Should -Match 'auto-expanding archive' }
        $result.Details | Should -Match ([regex]::Escape($note))
        $p.Row.Assessment=$p.Recommendations[0].Text='No hold marker was detected.'
        (New-LoaAssessmentPresentation @p).Summary | Should -Not -Match 'hold.*could not be verified'
    }
    It 'honours an archive gap across findings in either order (<note>)' -ForEach @(
        @{note='Archive status could not be verified.'; first=$true}
        @{note='Hold and archive state could not be verified this run.'; first=$false}
        @{note='Hold, retention and archive status could not be checked.'; first=$true}
        @{note="This run could not verify the mailbox's hold or archive state."; first=$false}
        @{note='Hold and auto-expanding archive state could not be verified this run.'; first=$true}
    ) {
        $tags=if ($first) { 'GUEST_REVIEW','EXO_RIGHTSIZE' } else { 'EXO_RIGHTSIZE','GUEST_REVIEW' }
        $p=New-WordingExample @{Tags=$tags;Context=@{MailboxHasArchive='False'};Facts=@{}}
        $p.Recommendations[[int](!$first)].Text=$note
        $p.Row.Assessment=$p.Recommendations.Text -join ' | '
        $r=New-LoaAssessmentPresentation @p
        $r.Status | Should -Be 'Reviewed'
        $r.Summary | Should -Match 'archive status could not be verified'
        $r.Summary | Should -Not -Match 'No active archive|Archive status is unknown'
        $r.Details | Should -Match ([regex]::Escape($note))
        ($r.Details -split ' \| ').Count | Should -Be 2
    }
    It 'retains positive archive evidence alongside uncertainty about <scope>' -ForEach @(
        @{scope='status';note='Hold and archive state could not be verified.'}
        @{scope='additional archives';note='Hold status and any additional archive state could not be verified.'}
    ) {
        $p=New-WordingExample @{Tags=@('EXO_RIGHTSIZE');Context=@{HasArchiveMailbox=$true;MailboxHasArchive='False'};Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text=$note
        $r=New-LoaAssessmentPresentation @p
        $r.Summary | Should -Match 'active archive'
        $r.Summary | Should -Not -Match 'No active archive'
        $r.Summary | Should -Match 'could not be verified'
        if ($scope -eq 'additional archives') { $r.Summary | Should -Match 'additional archive' }
    }
    It 'keeps the guest replacement deferred alongside a live phone line' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW','TEAMS_PHONE');Context=@{};Facts=@{GUEST_REVIEW=@{PhoneBlocked=$true};TEAMS_PHONE=@{Live=$true}}}
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'Defer the guest license replacement'
        $result.Summary | Should -Match 'active line|phone service is in use'
        ($result.Details -split ' \| ')[0] | Should -Match 'Defer the guest license replacement'
    }
    It 'distinguishes a selected <route> comparison from other account savings' -ForEach @(
        @{route='swap';swap=$true;amount=120}
        @{route='consolidation';swap=$false;amount=140}
    ) {
        $p=New-WordingExample @{Tags=@('SUITE_INVERSION','TEAMS_PHONE_RIGHTSIZE','INACTIVE_ADDON');Context=@{};Savings=265.20d
            Facts=@{TEAMS_PHONE_RIGHTSIZE=@{Swap=120;Consolidation=$(if ($swap) {100} else {140});SwapPreferred=$swap}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match "$route.*€$amount\.00"
        $summary | Should -Match 'account.*€265\.20'
        $summary | Should -Not -Match 'alternative could save €265'
    }
    It 'omits a <reason> phone alternative and preserves the booked account amount' -ForEach @(
        @{reason='deferred';warn=$true;booked=50}
        @{reason='deferred within the account total';warn=$true;booked=150}
        @{reason='larger than the account total';warn=$false;booked=50}
    ) {
        $p=New-WordingExample @{Tags=@('TEAMS_PHONE_RIGHTSIZE','INACTIVE_ADDON');Context=@{};Savings=$booked
            Facts=@{TEAMS_PHONE_RIGHTSIZE=@{Swap=120;Consolidation=100;SwapPreferred=$true;PhoneBlocked=$warn}
                    INACTIVE_ADDON=@{Savings=$booked}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        if ($warn) { $summary | Should -Match 'Defer.*phone service' }
        $summary | Should -Not -Match 'selected option alone|€120'
        $summary | Should -Not -Match 'estimate uses'
        $summary | Should -Match "account is €$booked\.00"
    }
    It 'retains E5 consolidation when the phone alternative is deferred' {
        $p=New-WordingExample @{Tags=@('SUITE_INVERSION','TEAMS_PHONE_RIGHTSIZE');Context=@{};Savings=100
            Facts=@{SUITE_INVERSION=@{Savings=100};TEAMS_PHONE_RIGHTSIZE=@{Swap=120;Consolidation=100;SwapPreferred=$true;PhoneBlocked=$true}}}
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'E5'
        $result.Summary | Should -Match 'Defer.*phone service'
        $result.Summary | Should -Not -Match 'estimate uses|€120'
        $result.Summary | Should -Match '€100\.00'
    }
    It 'keeps the active Copilot apps when there is also a meeting overlap and another finding' {
        $p=New-WordingExample @{Tags=@('COPILOT_ACTIVE','AI_OVERLAP_REVIEW','DUPLICATE');Context=@{CopilotActiveApps='Word, Teams'};Facts=@{}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'Copilot activity was recorded in Word, Teams'
    }
    It 'retains desktop access evidence even with no unchecked policies beside <_>' -ForEach 'E3_TO_E1','BIZ_DOWNGRADE','EXO_ONLY_DOWNGRADE' {
        $p=New-WordingExample @{Tags=@($_,'NEVER_ACTIVATED');Context=@{CpcUsageHours=8};Facts=@{}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'active Cloud PC may require desktop apps'
    }
    It 'keeps unchecked policy evidence when never activated accompanies <_>' -ForEach 'E3_TO_E1','BIZ_DOWNGRADE','EXO_ONLY_DOWNGRADE' {
        $p=New-WordingExample @{Tags=@($_,'NEVER_ACTIVATED');Context=@{};Facts=@{NEVER_ACTIVATED=@{Unchecked=@('Conditional Access policies')}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'could not verify Conditional Access policies'
    }
    It 'keeps unmeasured device evidence when a security finding accompanies a dormant administrator' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN','SECURITY_GAP');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Devices=$false}).Summary | Should -Match 'Device enrollment is unverified'
    }
    It 'keeps the mailbox measurement gap alongside a conversion and a security finding' {
        $p=New-WordingExample @{Tags=@('SECURITY_GAP','SHARED_MBX_CANDIDATE');Context=@{MissingDataSources=@('MailboxUsage')};Facts=@{}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'mailbox size is (unknown|unverified)'
    }
    It 'keeps archive and storage conditions alongside the Defender conversion alternative' {
        $p=New-WordingExample @{Tags=@('SHARED_MBX_CANDIDATE','SECURITY_GAP');Context=@{MissingDataSources=@('EmailActivity');ODFileCount=4};Facts=@{SHARED_MBX_CANDIDATE=@{Alternative=77}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'Email activity is unverified'
        $summary | Should -Not -Match 'received 0'
        $summary | Should -Match 'Archive status is unknown'
        $summary | Should -Match '4 OneDrive files'
    }
    It 'preserves a desktop measurement gap in longer combinations' {
        $p=New-WordingExample @{Tags=@('SPO_PLAN_MISMATCH','E3_TO_E1','NEVER_ACTIVATED');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Apps=$false}).Summary | Should -Match 'Desktop app use could not be verified'
    }
    It 'keeps an unavailable desktop measurement alongside a plan change' {
        $p=New-WordingExample @{Tags=@('SPO_PLAN_MISMATCH','E3_TO_E1');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Apps=$false}).Summary | Should -Match 'Desktop app use could not be verified'
    }
    It 'names the actual products in an add-on summary without changing the claim' {
        $p = New-WordingExample @{Tags=@('INACTIVE_ADDON');Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.FlaggedSkus = @('POWER_BI_PRO','VISIOCLIENT')
        $view = New-LoaAssessmentPresentation @p
        $view.Summary | Should -Match 'Power BI Pro, Visio Plan 2'
        $p.Recommendations[0].Metadata.FlaggedSkus | Should -Be @('POWER_BI_PRO','VISIOCLIENT')
    }
    It 'names an assignment error once and preserves the machine evidence' {
        $err = 'POWER_BI_PRO: CountViolation'
        $p = New-WordingExample @{Tags=@('LICENSE_ERROR');Context=@{LicenseErrors=$err};Facts=@{}}
        $p.Row.Assessment = $p.Recommendations[0].Text = "License assignment failed: $err."
        $view = New-LoaAssessmentPresentation @p
        $view.Details | Should -BeExactly 'License assignment failed: Power BI Pro: CountViolation.'
        $p.Context.LicenseErrors | Should -BeExactly $err
    }
    It 'does not treat an unavailable Copilot report as inactivity for <_>' -ForEach 'COPILOT_RECLAIM','COPILOT_WATCHLIST' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.Presentation.Measured=$false
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'unavailable'
        $summary | Should -Not -Match 'No Copilot|zero'
    }
    It 'retains audit evidence when the usage report is missing' {
        $p=New-WordingExample @{Tags=@('COPILOT_WATCHLIST');Context=@{};Facts=@{COPILOT_WATCHLIST=@{Measured=$false; AuditUse=$true}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'audit log'
    }
    It 'keeps held room evidence and removes the unconditional option' {
        $p=New-WordingExample ($examples | Where-Object Id -eq C01)
        $p.Row.Assessment=$p.Recommendations[0].Text='Keep suite coverage. Booking-only resource mailboxes require no license at all. Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use.'
        $result=New-LoaAssessmentPresentation @p
        $result.Details | Should -Match 'Keep suite coverage'
        $result.Details | Should -Not -Match 'remove the license entirely|require no license'
    }
    It 'retains concurrent blockers without offering the downgrade' {
        $p=New-WordingExample @{Tags=@('E3_TO_E1');Context=@{};Facts=@{E3_TO_E1=@{CloudPcBlocked=$true}}}
        $p.Recommendations[0].Metadata.ExchangeDlpBlockedSkus=@('E3')
        $p.Recommendations[0].Metadata.TeamsPhoneBlockedSkus=@('E3')
        $summary=(New-LoaAssessmentPresentation @p).Summary
        foreach ($risk in 'phone','data loss prevention','Cloud PC') { $summary | Should -Match $risk }
        $summary | Should -Not -Match 'E1 may fit'
    }
    It 'warns about unverified retention and active phone service even outside guest accounts' {
        $p=New-WordingExample @{Tags=@('DORMANT','TEAMS_PHONE');Context=@{};Savings=100;Facts=@{DORMANT=@{VerifyHold=$true};TEAMS_PHONE=@{Live=$true}}}
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*phone.*depends'
        $result.Details.Split('|')[0] | Should -Match 'phone'
    }
    It 'keeps unverified retention visible on <_>' -ForEach 'AUTOMATION_ACCOUNT','BACKGROUND_SYNC' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Savings=80;Facts=@{}}
        $p.Recommendations[0].Metadata.Presentation.VerifyHold=$true
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*depends'
        $result.Details | Should -Match 'hold'
    }
    It 'does not infer mailbox exposure from OneDrive-only evidence' {
        $p=New-WordingExample @{Tags=@('UNLICENSED_DATA');Context=@{MailboxSizeMB=20; ODFileCount=42};Facts=@{UNLICENSED_DATA=@{Mail=$false}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Not -Match 'mail'
    }
    It 'names the chosen Teams Phone route without adding the alternatives' {
        $p=New-WordingExample @{Tags=@('SUITE_INVERSION','TEAMS_PHONE_RIGHTSIZE');Context=@{};Savings=120;Facts=@{TEAMS_PHONE_RIGHTSIZE=@{Swap=120; Consolidation=100; SwapPreferred=$true}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'alternative.*swap.*120.00'
        $summary | Should -Not -Match '220'
    }
    It 'PreservesRepeatedTagsByOrdinal and leaves inputs untouched' {
        $p = New-WordingExample @{Tags=@('OVERLAPPING','OVERLAPPING'); Context=@{}; Facts=@{}}
        $p.Recommendations[1].Text='A different product.'
        $p.Row.Assessment='Supporting evidence for OVERLAPPING. | A different product.'
        $copy=ConvertTo-Json $p -Depth 10
        $result=New-LoaAssessmentPresentation @p
        $result.Details | Should -Match 'OVERLAPPING\. \| A different product'
        ConvertTo-Json $p -Depth 10 | Should -BeExactly $copy
    }
    It 'RejectsUnalignedDetails' {
        $p=New-WordingExample $examples[0]
        $p.Row.Assessment+=' | injected'
        (New-LoaAssessmentPresentation @p).Status | Should -Be Legacy
    }
    It 'AcceptsNullRecommendations' {
        $p=New-WordingExample $examples[-1]
        $p.Recommendations=$null
        (New-LoaAssessmentPresentation @p).Status | Should -Be NoFinding
    }
    It 'expands partial coverage without invented findings' {
        $p=New-WordingExample @{Tags=@('NEW_TAG','DORMANT');Context=@{};Facts=@{}}
        $r=New-LoaAssessmentPresentation @p
        $r.Status | Should -Be Partial
        $r.Summary | Should -BeNullOrEmpty
        $r.Details | Should -Match '^Supporting evidence for NEW_TAG'
    }
    It 'does not merge equal prices on unrelated targets' {
        $p=New-WordingExample ($examples | Where-Object Id -eq C04)
        $p.Recommendations[2].Metadata.Presentation.Target='Another plan'
        ([regex]::Matches((New-LoaAssessmentPresentation @p).Summary,'77\.28')).Count | Should -Be 2
    }
    It 'reports the supplied period <_>' -ForEach 'D7','D30','D90','D180' {
        $p=New-WordingExample ($examples | Where-Object Id -eq S60)
        $p.ReportPeriod=$_
        (New-LoaAssessmentPresentation @p).Summary | Should -Match "$($_.Substring(1)) days"
    }
}
