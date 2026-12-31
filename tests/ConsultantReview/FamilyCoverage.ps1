using module ../../modules/Classes.psm1

# Source positions are potential paths. A scenario default and repeated assignments
# are separate here even if several writes ultimately yield a single finding.
function Get-ReviewFamilyLedger($Inventory,$Advice,$Actions,$Decisions) {
    $owners=@{
        Route='Licensing team'; Protection='Control owner'; Observation='Service owner'
        Identity='Identity team'; Package='Action owner'; Collection='Audit operator'
        Desktop='Application owner'; Held='Service owner'; Definition='Scenario maintainer'
        Tenant='Tenant administrator'; Price='Subscription owner'
    }
    $rules=@{
        '245-SharePointMismatch.ps1/SPO_PLAN_MISMATCH'='Plan2Need'
        '105-TeamsPhone.ps1/TEAMS_PHONE'='PhoneRoute'
        '174-PowerBiPpuAccessReview.ps1/PBI_PPU_ACCESS_REVIEW'='PremiumAccess'
        '110-ComplianceGaps.ps1/CA_COMPLIANCE'='CaMembership'
    }
    $byKey=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($d in $Decisions) {
        $names=@($Inventory.Producers.Keys | Where-Object { $_.StartsWith("$($d.Card)-",[StringComparison]::Ordinal) })
        if ($names.Count -ne 1 -or $Inventory.Producers[$names[0]].Family -cne $d.Family -or
            !$d.Evidence.Trim() -or !$d.Boundary.Trim()) { throw "Invalid disposition for $($d.Card)" }
        foreach ($tag in $d.Tags.Split(' ')) {
            $key="$($names[0])/$tag"
            if (!$byKey.TryAdd($key,$d)) { throw "Duplicate disposition $key" }
        }
    }

    $used=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in $Inventory.Producers.Keys) {
        $p=$Inventory.Producers[$name]
        $source=$Advice.Producers[$name]
        $tags=@($p.Default)+$p.Assignments
        if (!$source.Decision -or (($source.Tags | Sort-Object) -join ',') -cne
            (($tags | Sort-Object -Unique -CaseSensitive) -join ',')) { throw "Advisory mismatch $name" }
        $sites=[ordered]@{Default=$p.Default}
        for ($i=1;$i -lt $tags.Count;$i++) { $sites["Write$i"]=$tags[$i] }
        # A late step in Helpers that renames a card belongs to the one producer whose card it renames.
        # Register item 36: Set-LoaDuplicateClaimKept turns a 070 claim into its EUR 0 note.
        foreach ($pair in $Inventory.Retags) {
            $hold,$tag=$pair.Split('/')
            $retagOwner=switch -CaseSensitive ($pair) {
                'Set-LoaCopilotPlanHold/FRONTLINE_BLOCKED' { '080-FrontlinePipeline.ps1' }
                'Set-LoaAvdRightsHold/FRONTLINE_BLOCKED' { '080-FrontlinePipeline.ps1' }
                'Set-LoaDuplicateClaimKept/DUPLICATE_NOTE' { '070-DuplicateDetection.ps1' }
                default { throw "Unknown hold $pair" }
            }
            if ($retagOwner -cne $name) { continue }
            if ($sites.Contains($hold)) { throw "Unknown hold $pair" }
            $sites[$hold]=$tag
        }
        foreach ($site in $sites.Keys) {
            $tag=$sites[$site]
            $key="$name/$tag"
            if (!$byKey.ContainsKey($key)) { throw "No disposition $key" }
            $null=$used.Add($key)
            $d=$byKey[$key]
            $rule=$rules[$key]
            $answer=$Inventory.Answers[$key]
            if ($rule) {
                if ($d.Disposition -cne $rule -or !$answer -or !$answer.Slots -or !$answer.Witness -or
                    !$answer.Retain -or !$answer.Dependencies) { throw "Missing answer boundary $key" }
            } elseif ($answer -or $d.Disposition -cnotin $owners.Keys) { throw "Unapproved answer $key" }
            # Source order is independently pinned by Get-ReviewSourceInventory.
            # Both CA tags have a second write for Rooms. The default 110 and 174 tags do not own an occurrence.
            if ($tag -ceq 'PBI_REVIEW' -and $site -ceq 'Default') {
                $d=[pscustomobject]@{Disposition='Definition';Evidence='Power BI definition'
                    Boundary='Each emitted finding has an explicit tag'}
            } elseif ($tag -ceq 'PBI_REVIEW' -and $site -ceq 'Write2') {
                $d=[pscustomobject]@{Disposition='Price';Evidence='Unpriced overlap'
                    Boundary='A missing add-on price is not an activity gap'}
            } elseif ($tag -ceq 'COMPLIANCE_GAP' -and $site -ceq 'Default') {
                $d=[pscustomobject]@{Disposition='Definition';Evidence='Compliance definition'
                    Boundary='Each emitted finding has an explicit tag'}
            } elseif ($tag -ceq 'CA_MDO_COMBINED' -and $site -ceq 'Write3') {
                $d=[pscustomobject]@{Disposition='Protection';Evidence='Both controls charged'
                    Boundary='A membership answer cannot settle the combined compliance charge'}
            } elseif ($tag -ceq 'CA_MDO_COMBINED' -and $site -ceq 'Write5') {
                $d=[pscustomobject]@{Disposition='Protection';Evidence='Only Defender charged'
                    Boundary='Room coverage remains unresolved independently of the Defender charge'}
            } elseif ($rule -ceq 'CaMembership' -and $site -ceq 'Write6') {
                $rule=$null
                $d=[pscustomobject]@{Disposition='Protection';Evidence='Rooms-only coverage'
                    Boundary='Room coverage has no booked charge and cannot establish individual membership'}
            } elseif ($rule -ceq 'PremiumAccess' -and $site -ceq 'Default') {
                $rule=$null
                $d=[pscustomobject]@{Disposition='Definition';Evidence='Power BI definition'
                    Boundary='The explicit write owns the access finding'}
            }
            [pscustomobject]@{
                Family=$p.Family; Producer=$name; Site=$site; Tag=$tag
                Disposition=$d.Disposition; Rule=$rule; Evidence=$d.Evidence; Boundary=$d.Boundary
                Owner=if ($rule) { 'Consultant' } else { $owners[$d.Disposition] }
                Yes=if ($rule) { $answer.Yes } else { 'Prohibited' }
                No=if ($rule) { $answer.No } else { 'Prohibited' }
                Action=$Actions[$tag].Action
                Slots=if ($rule) { $answer.Slots } else { 'No editable clause' }
                Dependency=if ($rule) { $answer.Dependencies } else { $d.Boundary }
                Retain=if ($rule) { $answer.Retain } else { $source.Decision }
            }
        }
    }
    foreach ($tag in $Actions.Keys) {
        if (!$Actions[$tag].Action -or $tag -cnotin ($Decisions.Tags -split ' ')) { throw "Unmapped action $tag" }
    }
    if ($used.Count -ne $byKey.Count) { throw 'Disposition for unknown producer or tag' }
}

# Apply the real classifier to deliberately unproven occurrences, even for
# a tag which could allow editing on a different evidence path.
function New-FamilyBoundary($Rows) {
    $run=@{RunKey=[guid]::NewGuid().ToString('N');Schema=1;Stamp='20261220_100000';Profile='Standard'
        Settings=@{AssessmentTextMode='Reviewed';Period='D90'};SourceGaps=@();Accounts=@();Failed=0}
    foreach ($row in $Rows) {
        $id=[guid]::NewGuid().ToString('N')
        $account=@{AccountKey=$id;Row=$run.Accounts.Count+1;Findings=@();ScopeGaps=@()}
        foreach ($position in 1,2,3) {
            $account.Findings+=@{
                RunKey=$run.RunKey;AccountKey=$id;OccurrenceKey=[guid]::NewGuid().ToString('N')
                Position=$position;DisplayOrdinal=$position;Winner=($position -eq 1)
                Tag=$row.Tag;Producer=$row.Producer;Reason='Unclassified'
                Confidence=if ($position -eq 3) { 'High' } else { 'Review' }
                Financial=@{AccountKey=$id;Savings=0;ComplianceCost=0}
            }
        }
        $run.Accounts+=$account
    }
    $run
}

function Assert-FamilyAccounting($Run,$Queue) {
    $expected=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($a in $Run.Accounts) {
        foreach ($f in $a.Findings) {
            $kind=if ($f.Confidence -ceq 'Review') { 'Unsupported/NoApprovedRule' } else { 'Excluded/NoIndependentQuestion' }
            $expected.Add($f.OccurrenceKey,"$($a.AccountKey)/$($a.Row)/$($f.Position)/$kind")
        }
    }
    if ($Queue.Links.Count -or $Queue.Questions.Count) { throw 'Unapproved occurrence became editable.' }
    foreach ($bucket in 'Unsupported','Excluded') {
        foreach ($item in $Queue[$bucket]) {
            $actual="$($item.AccountKey)/$($item.Row)/$($item.Position)/$bucket/$($item.Reason)"
            if ($expected[$item.OccurrenceKey] -cne $actual -or !$expected.Remove($item.OccurrenceKey)) {
                throw 'Duplicate, invented or reassigned occurrence.'
            }
        }
    }
    if ($expected.Count) { throw 'Lost occurrence.' }
}

# Isolate one real producer so the paired seat differs on a specific gate.
# Publication, costs, conflicts and versioned safety use the end-to-end suites.
function Invoke-FamilyWitness($Id,$Definitions,$Catalog,[switch]$Twin,[string]$Mode) {
    $ctx=[UserContext]::new()
    $ctx.UPN='Seat'
    $ctx.IsLicensed=$ctx.IsAccountEnabled=$true
    $ctx.SkuList=@('ENTERPRISEPACK')
    $ctx.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
    $ctx.Capabilities=@{}
    $tenant=@{SkuData=$Catalog;ReportPeriod='D90';AvailableData=@('ActivityData')
        IncludeAssessmentText=$true;AdminRolesLoaded=$true;AdminRolesComplete=$true}
    switch ($Id) {
        28 {
            $ctx.SkuList=@('INTUNE_A_D')
            $ctx.ManagedDeviceCount=1
            $tenant.ManagedDevicesLoaded=$true
            if ($Twin) { $ctx.SkuList+='ENTERPRISEPACK' }
        }
        60 { $ctx.IsAdmin=!$Twin }
        105 {
            $ctx.SkuList=@('MCOEV')
            $tenant.SkuData=@{TeamsPhoneSkus=@('MCOEV');CallingPlanSkus=@()
                CallingPlanZeroMinuteSkus=@();CallingPlanConsumptionSkus=@()}
            if ($Twin) {
                $tenant.AvailableData+='PstnData'
                $tenant.PstnWindowDays=90
                $tenant.PstnDataComplete=$tenant.PstnDirectRoutingComplete=$tenant.PstnDirectRoutingLoaded=$true
                $tenant.PstnCallProfile=@{Seat=@{Total=0;Conference=0;DirectRouting=1}}
            }
        }
        110 {
            if (!$Twin) { $ctx.CaPolicies='Scope' }
            $tenant.CaDataLoaded=$true
            if ($Mode -in 'ChargedCombined','RoomsCombined') {
                $ctx.MdoPolicyCoverage='Policy'
                $ctx.MdoCoverageNonBuiltIn=$true
            }
            if ($Mode -in 'RoomsOnly','RoomsCombined','KnownPerson','RoomDevice') {
                $ctx.SkuList=@('Microsoft_Teams_Rooms_Pro')
                $ctx.EffectiveSkuSet=Get-LoaEffectiveSkuSet -SkuList $ctx.SkuList -SuiteIncludes $Catalog.SuiteIncludes -DisabledPlans $null
                if ($Mode -eq 'KnownPerson') { $ctx.MailboxType='UserMailbox' }
            } elseif ($Mode -eq 'Unlicensed') {
                $ctx.SkuList=@()
                $ctx.IsLicensed=$false
            }
            if ($Mode -in 'RoomDevice','RoomWithoutP1') {
                $ctx.IsRoomOrEquipment=$true
                $ctx.MailboxType='RoomMailbox'
            }
        }
        174 {
            $ctx.UPN='seat'+[char]64+'invalid'
            $ctx.SkuList=@('POWER_BI_PRO')
            $tenant.AvailableData+='PbiActivityData'
            $event=[pscustomobject]@{UserId=$ctx.UPN;Activity='ViewReport';IsSuccess=$true;WorkspaceId='fixture'
                DatasetId='';CreationTime='2026-12-01T10:00:00Z'}
            $tenant.PbiActivityProfile=ConvertTo-PbiUserProfile -Rows @($event)
            $tenant.PbiWorkspaceMap=@{fixture=@{Name='Sample';IsShared=$true;Type='Workspace';IsPpu=(!$Twin)
                Sku=if ($Twin) {'Shared'} else {'PPU'}
                CapacityState='Active';CapacityId='fixture';AllowsFreeViewers=$false;IsTrial=$false;IsUnresolvedCapacity=$false}}
            $tenant.PbiDatasetMap=@{}
            $tenant.PbiActivityComplete=$true
            $tenant.PbiActivityWindowDays=27
        }
        175 {
            $ctx.SkuList=@('POWER_BI_PRO')
            $tenant.HasPbiPremiumCapacity=$true
            if ($Twin) { $tenant.AvailableData+='PbiActivityData' }
        }
        235 {
            $null=$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
            $ctx.ODStorageMB=if ($Twin) { 1499 } else { 1500 }
        }
        245 {
            $null=$ctx.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
            $ctx.SharePoint=@{'Viewed Or Edited File Count'=[int]$Twin.IsPresent;'Visited Page Count'=0
                'Shared Internally File Count'=0;'Shared Externally File Count'=0}
            $ctx.SPTotal=[int]$Twin.IsPresent
        }
        279 {
            $ctx.SkuList=@('OFFICESUBSCRIPTION')
            $ctx.M365App=[pscustomobject]@{Measured=$true}
            $ctx.UsesWeb=$true
            $ctx.UsesDesktop=$Twin.IsPresent
        }
        283 {
            $ctx.SkuList=@('POWERAPPS_PER_USER')
            $tenant.AvailableData+='AuditLogData'
            $tenant.AuditLogIngestionEnabled=$tenant.AuditLogCoverageConfirmed=$true
            $tenant.AuditLogLoaded=$tenant.AuditLogComplete=$true
            $tenant.AuditLogDaysRead=$tenant.AuditLogWindowDays=90
            $tenant.AuditLogProfile=@{Seat=@{}}
            $tenant.AuditLogFamilies=@{}
            foreach ($key in 'powerapps','flow','copilot') {
                $tenant.AuditLogFamilies[$key]=@{Loaded=$true;Complete=$true;PipelineObserved=$true;DaysRead=90}
            }
            # The firing arm is hypothetical. Never extend the real collector list.
            $tenant.AuditLogConfirmedFamilies=if ($Twin) { @(Get-AuditLogConfirmedFamilies) } else { @('powerapps','flow','copilot') }
            Set-AuditLogContextFields -Ctx $ctx -Upn $ctx.UPN -Tenant $tenant
        }
        default { throw "Unknown witness $Id" }
    }
    $selected=@($Definitions | Where-Object Priority -eq $Id)
    if ($selected.Count -ne 1) { throw "Missing scenario $Id" }
    $trace=[Collections.Generic.List[object]]::new()
    Reset-ScenarioErrorTotal
    $cards=@(Invoke-Scenarios $selected $ctx $tenant -ReviewTrace $trace)
    if (Get-ScenarioErrorTotal) { throw "Scenario error $Id" }
    $run=@{RunKey=[guid]::NewGuid().ToString('N');Schema=1;Stamp='20261220_100000';Profile='Standard'
        Settings=@{AssessmentTextMode='Reviewed';Period='D90'};SourceGaps=@();Accounts=@();Failed=0
        Producers=$Definitions._SourceFile;Index=@{}}
    if ($cards.Count) {
        $row=[pscustomobject]@{'User Principal Name'=$ctx.UPN;'All Tags'=($cards.Tag -join '; ')
            'Assessment Summary'='Sample';'Assessment Details'=($cards.Text -join ' | ')}
        Add-LoaReviewOccurrence $run $row $cards $trace Reviewed $ctx $tenant.AvailableData -SharePointLoaded $true
        $a=$run.Index[$ctx.UPN].Record
        $a.Row=1
        $a.RowHash='F'*64
        $run.Accounts+=@($a)
    }
    @{Run=$run;Cards=$cards}
}

# Tenant observations have no account locator. Each row references the test
# that checks the underlying financial rule or report.
function Get-ReviewTenantLedger {
    $rows=@'
Key,Owner,Control,Boundary
Unassigned,Subscription owner,RemediationEngine,An unassigned pool has no personal membership
PaidAssumption,Subscription owner,PaidPool,Only proven paid units may enter the priced pool
Price,Subscription owner,TenantSpend,An unknown price cannot be supplied by an individual answer
CountedSpend,Subscription owner,TenantSpend,Counted subscription cost is distinct from assessed savings
Rooms,Resource owner,RemediationEngine,Tenant room capacity and conversion limits apply across accounts
Capacity,Capacity owner,SummaryEngine,Capacity and pooled trade-offs cannot be attributed to one viewer
Subscription,Subscription owner,SummaryEngine,Expiry and renewal terms belong to the agreement
Trial,Subscription owner,TrialReaders,An avoided purchase is conditional on a future conversion
Coverage,Security owner,SummaryEngine,Aggregate policy coverage cannot establish account membership
Collection,Audit operator,SummaryEngine,Recollect a missing source instead of approving a count
Activation,Application owner,SummaryEngine,Aggregate usage and activation counts cannot establish personal need
'@
    $rows | ConvertFrom-Csv | Select-Object *,@{Name='Action';Expression={'No individual question'}}
}

# Queue projection only. Neither synthetic record is a publication receipt.
# The same phone fact is held on one account and repeated on the other.
function New-FamilyMixedRun($Row) {
    $run=New-FamilyBoundary @($Row,$Row)
    $run.QueueVersion=2
    $run.Attempted=2
    $run.Skipped=0
    $run.PopulationComplete=$true
    $run.Safety=@{Version=1;Digest='B'*64;SourceDigest='C'*64;Proof=@()}
    foreach ($a in $run.Accounts) {
        $a.Findings=@($a.Findings[0],$a.Findings[1])
        $a.RowHash='D'*64
        $a.SummaryHash='E'*64
        $a.Status='Reviewed'
        $a.DisplayReady=$true
        $run.Safety.Proof+=@(@{AccountKey=$a.AccountKey;RowHash=$a.RowHash;PlanMatches=$true;StableTarget=$true
            Savings=0;Compliance=0;PackageTags=@();ComplianceTags=@()})
        foreach ($f in $a.Findings) {
            $f.DetailHash='F'*64
            if ($a.Row -eq 1 -and $f.Position -eq 2) {
                if ($row.Tag -ceq 'SPO_PLAN_MISMATCH') {
                    $f.Reason='Plan2Need'
                    $f.Dimension='SharePoint'
                    $f.Branch=$row.Tag
                }
                continue
            }
            $f.Tag=$f.Branch='TEAMS_PHONE'
            $f.Producer='105-TeamsPhone.ps1'
            $f.Dimension='Voice'
            $f.Reason='PhoneRoute'
            $f.SourceComplete=$true
            $f.Facts=@{Live=$false;Calls=0;Direct=0;Days=90;NumberProtection=$false;ZeroMinute=$false}
        }
    }
    $run.Safety.ProofHash=& (Get-Module ConsultantReview) {param($s) Get-ReviewProofHash $s} $run.Safety
    $run
}
