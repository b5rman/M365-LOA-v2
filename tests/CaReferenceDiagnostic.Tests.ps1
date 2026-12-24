BeforeAll {
    $root=Split-Path $PSScriptRoot
    $tool=Join-Path $root 'tools/Invoke-CaReferenceDiagnostic.ps1'
    . $tool
    Import-Module "$root/modules/CaConsultantDiagnostics.psm1" -Force -ErrorAction Stop
    function Get-FixtureKey([int]$Number) { [guid]::new($Number,0,0,[byte[]]::new(8)).ToString() }
    function Get-FixturePolicy($Number=1000,$State='enabled') {
        @{id=Get-FixtureKey $Number;displayName='PRIVATE-LABEL';state=$State
          conditions=@{users=@{includeUsers=@('All');excludeUsers=@(Get-FixtureKey 1);excludeGroups=@(Get-FixtureKey 171)}}}
    }
    function Get-FixtureActivity($Action='Delete group',$Time='2026-01-01T10:00:00Z',$Target=171) {
        @{id=[guid]::NewGuid().ToString()+'/opaque';activityDisplayName=$Action;result='success'
          activityDateTime=$Time;initiatedBy='PRIVATE-ACTOR'
          targetResources=@(@{id=Get-FixtureKey $Target;type='Group';displayName='PRIVATE-HISTORY'})}
    }
    function Get-FixtureReply($Body,$Status=200,$Delay=0) { @{Status=$Status;Body=$Body;Delay=$Delay} }
    function Initialize-FixtureDirectory {
        $script:rules=@(Get-FixturePolicy)
        $script:events=@()
        $script:trace=[Collections.Generic.List[string]]::new()
        $script:overrides=@{}
        $script:time=@{Seconds=0;Waits=@()}
        $script:budget=Get-CaScanBudget -Clock {$time.Seconds} -Wait {param($s) $time.Seconds+=$s; $time.Waits+=$s}
        $script:fake={
            param($method,$uri)
            $trace.Add("$method $uri")
            if ($method -cne 'GET') { throw 'Unexpected method' }
            $path=([uri]$uri).AbsolutePath.Substring(6)
            $id=$path.Split('/')[-1]
            foreach ($pattern in $overrides.Keys) {
                if ($path -match $pattern) { return & $overrides[$pattern] $uri $id }
            }
            switch -Wildcard ($path) {
                'identity/conditionalAccess/policies' { Get-FixtureReply @{value=$rules} }
                'identity/conditionalAccess/policies/*' { Get-FixtureReply ($rules | Where-Object id -eq $id) }
                'groups/*' { Get-FixtureReply $null 404 }
                'directory/deletedItems/*' { Get-FixtureReply $null 404 }
                'auditLogs/directoryAudits' { Get-FixtureReply @{value=$events} }
                'directoryRoleTemplates/*' { Get-FixtureReply @{id=$id} }
                'users/*' { Get-FixtureReply @{id=$id} }
                default { throw 'Unexpected route' }
            }
        }
    }
    function Read-Fixture {
        $scan=Invoke-LoaCaReferenceScan -Request $fake -Budget $budget
        $result=Get-LoaCaReferenceIssue -Scan $scan
        @{Scan=$scan;Result=$result}
    }
}

Describe 'Independent assignment evidence' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'T1 discovers the unresolved exclusion without any earlier LOA or membership request' {
        $pair=Read-Fixture
        $r=$pair.Result
        $r.Result | Should -BeExactly COMPLETE
        $r.ExcludedUsers | Should -Be 1
        $r.ResolvedExcludedUsers | Should -Be 1
        $r.ExcludedGroups | Should -Be 1
        $r.Issues.Count | Should -Be 1
        $r.Issues[0].State | Should -BeExactly LikelyOrphan
        $r.Issues[0].Evidence.Deletes | Should -Be 0
        $r.Issues[0].Evidence.Restores | Should -Be 0
        $r.Issues[0].Source | Should -BeExactly ReferenceScan
        $trace.Count | Should -Be 6
        $trace[1] | Should -Match '/groups/'
        $trace[-1] | Should -Match '/policies/'
        ($r | ConvertTo-Json -Depth 10) | Should -Not -Match 'PRIVATE|[a-f0-9]{8}-|https:'
    }
}

Describe 'Inventory, typed keys and lifecycle' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'T3 keeps every side and state and rechecks once per policy' {
        $rules+=Get-FixturePolicy 1001 disabled
        $rules+=Get-FixturePolicy 1002 enabledForReportingButNotEnforced
        $rules[1].conditions.users.includeGroups=@((Get-FixtureKey 171).ToUpperInvariant())
        $rules[2].conditions.users.includeRoles=@(Get-FixtureKey 171)
        $rules[2].conditions.users.excludeRoles=@(Get-FixtureKey 171)
        $rules[2].conditions.users.includeUsers=@('GuestsOrExternalUsers')
        $r=(Read-Fixture).Result
        $r.Result | Should -Be COMPLETE
        $r.PoliciesWith404 | Should -Be 3
        $r.EnabledWith404 | Should -Be 1
        $r.MissingObjects | Should -Be 1
        $r.Reference404s | Should -Be 4
        $r.Issues[0].Uses.Count | Should -Be 4
        $r.Rechecks | Should -Be 3
        @($trace -match '/groups/').Count | Should -Be 1
        @($trace -match '/directoryRoleTemplates/').Count | Should -Be 1
        @($trace -match '/users/').Count | Should -Be 1
        @($trace -match '/policies/').Count | Should -Be 3
    }
    It 'T4 separates missing user and role references from a healthy group in a disabled policy' {
        $rules[0].state='disabled'
        $rules[0].conditions.users.excludeRoles=@(Get-FixtureKey 3)
        $overrides['^groups/']={param($url,$id) $null=$url; Get-FixtureReply @{id=$id}}
        $overrides['^(users|directoryRoleTemplates)/']={Get-FixtureReply $null 404}
        $r=(Read-Fixture).Result
        $r.EnabledWith404 | Should -Be 0
        $r.ResolvedExcludedUsers | Should -Be 0
        $r.Issues.ObjectType | Should -Be @('Role','User')
        @($r.Issues | Where-Object State -ne Unresolved).Count | Should -Be 0
        $trace.Count | Should -Be 4
    }
    It 'accepts workload-only, guest objects and absent optional selectors' {
        $rules[0].conditions=@{clientApplications=@{includeServicePrincipals=@('ServicePrincipalsInMyTenant')}}
        $rules+=Get-FixturePolicy 1002
        $rules[1].conditions.users=@{includeGuestsOrExternalUsers=@{guestOrExternalUserTypes='b2bCollaborationGuest, b2bDirectConnectUser';externalTenants=@{membershipKind='all'}}}
        $rules+=Get-FixturePolicy 1003
        $rules[2].conditions.users=@{includeUsers=@('None')}
        (Read-Fixture).Result.Result | Should -Be COMPLETE
        $trace.Count | Should -Be 1
    }
    It 'keeps known references but marks coverage partial for an unknown user selector' {
        $rules[0].conditions.users.futureSelector=@('PRIVATE-SELECTOR')
        $r=(Read-Fixture).Result
        $r.Result | Should -BeExactly PARTIAL
        $r.IncompletePolicies | Should -Be 1
        $r.MissingObjects | Should -Be 1
        $r.Issues[0].State | Should -Not -Be LikelyOrphan
        ($r | ConvertTo-Json -Depth 10) | Should -Not -Match 'PRIVATE-SELECTOR|futureSelector'
    }
    It 'does not treat an unrecognized user selector as a workload-only policy' {
        $rules[0].conditions=@{
            users=@{includeGroup=@(Get-FixtureKey 171)}
            clientApplications=@{includeServicePrincipals=@('ServicePrincipalsInMyTenant')}
        }
        $pair=Read-Fixture
        $pair.Result.Result | Should -BeExactly PARTIAL
        $pair.Result.IncompletePolicies | Should -Be 1
        $pair.Scan.Policies[$rules[0].id].Workload | Should -BeFalse
        $trace.Count | Should -Be 1
    }
    It 'ignores OData annotations alongside supported selectors' {
        $rules[0].conditions.users['@odata.type']='#microsoft.graph.conditionalAccessUsers'
        $rules[0].conditions.users['excludeGroups@odata.count']=1
        $r=(Read-Fixture).Result
        $r.Result | Should -BeExactly COMPLETE
        $r.IncompletePolicies | Should -Be 0
        $r.Reference404s | Should -Be 1
    }
    It 'keeps known positives with lower bound coverage on a malformed <Field>' -ForEach @(
        @{Field='excludeGroups';Bad='bad'}
        @{Field='includeGroups';Bad=@('All')}
        @{Field='excludeUsers';Bad=@('All')}
        @{Field='includeGuestsOrExternalUsers';Bad=@{guestOrExternalUserTypes='invalid'}}
        @{Field='includeUsers';Bad=@('None','All')}
    ) {
        $rules+=Get-FixturePolicy 1001
        $rules[1].conditions.users[$Field]=$Bad
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.IncompletePolicies | Should -BeGreaterThan 0
        $r.Issues[0].State | Should -Not -Be LikelyOrphan
        $r.MissingObjects | Should -Be 1
    }
    It 'never upgrades a deleted-store <Status> to an orphan or accepts a different key or type' -ForEach @(
        @{Status=403;Type='group';Key=171;State='Unresolved'}
        @{Status=200;Type='user';Key=171;State='Unresolved'}
        @{Status=200;Type='group';Key=172;State='Unresolved'}
        @{Status=200;Type='group';Key=171;State='DeletedGroup'}
    ) {
        $deletedReply=Get-FixtureReply @{id=Get-FixtureKey $Key;'@odata.type'="#microsoft.graph.$Type"} $Status
        $overrides['^directory/deletedItems/']={ $deletedReply }
        $r=(Read-Fixture).Result
        $r.Issues[0].State | Should -Be $State
        if ($State -eq 'Unresolved') { $r.Result | Should -Be PARTIAL }
        $r.Issues[0].Evidence.Active | Should -Be HTTP404
    }
    It 'rejects a recheck that is <_>' -ForEach 'removed','state','side','denied','wrong-key' {
        $change=$_
        $overrides['/policies/']={
            $p=Get-FixturePolicy
            switch ($change) {
                removed { return Get-FixtureReply $null 404 }
                state { $p.state='disabled' }
                side { $p.conditions.users.includeGroups=$p.conditions.users.excludeGroups; $p.conditions.users.excludeGroups=@() }
                denied { return Get-FixtureReply $null 403 }
                'wrong-key' { $p.id=Get-FixtureKey 999 }
            }
            Get-FixtureReply $p
        }
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].State | Should -Not -Be LikelyOrphan
        $r.Issues[0].Uses[0].Recheck | Should -Not -Be Confirmed
    }
    It 'matches exact targets, actions and successful outcomes, sorting by UTC before deciding' {
        $script:events=@((Get-FixtureActivity 'Hard Delete group' '2026-03-01T10:00:00Z'),(Get-FixtureActivity 'Restore group' '2026-02-01T10:00:00Z'),
            (Get-FixtureActivity),(Get-FixtureActivity 'Delete user'),(Get-FixtureActivity -Action 'Restore group' -Time '2026-04-01T10:00:00Z' -Target 172),
            (Get-FixtureActivity 'Update group'),(Get-FixtureActivity 'Restore group' '2026-05-01T10:00:00Z'))
        $events[-1].result='failure'
        $r=(Read-Fixture).Result
        $r.Issues[0].State | Should -Be HistoricalDeletion
        $e=$r.Issues[0].Evidence
        $e.Restores | Should -Be 1
        $e.Deletes | Should -Be 1
        $e.HardDeletes | Should -Be 1
        ($r | ConvertTo-Json -Depth 10) | Should -Not -Match 'PRIVATE'
    }
    It 'withholds a diagnosis when the restore time is <_>' -ForEach '2026-01-02T10:00:00Z','2026-01-01T11:00:00+01:00','bad' {
        $script:events=@((Get-FixtureActivity 'Restore group' $_),(Get-FixtureActivity))
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].State | Should -Be Conflict
    }
    It 'distinguishes a denied history read from verified zero' {
        $overrides['^auditLogs/']={Get-FixtureReply $null 403}
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].State | Should -Be Unresolved
        $r.Issues[0].Evidence.Deleted | Should -Be HTTP404
        $r.Issues[0].Evidence.History | Should -Be HTTP403
        ($null -eq $r.Issues[0].Evidence.Deletes) | Should -BeTrue
    }
}

Describe 'Request and page boundaries' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'refuses a write at the adapter and never forwards a malformed or cross-origin link' {
        { Invoke-CaRead $fake $budget List -Method POST } | Should -Throw
        $base=Get-CaRoute List
        $next=$base+'&$skiptoken=opaque'
        foreach ($bad in $next.Replace('https:','http:'),$next.Replace('.com/','.com:444/'),$next.Replace('.com/','.com@else.invalid/'),
            $next.Replace('/v1.0/','/beta/'),$next.Replace('policies','other'),$next.Replace('200','999'),($next+'#frag'),
            ($next+'&$expand=users'),($next+'&$skiptoken=two'),$base) {
            { Invoke-CaRead $fake $budget List -Next $bad } | Should -Throw
        }
        $trace.Count | Should -Be 0
        $budget.Attempts | Should -Be 0
    }
    It 'retains a failed inventory as unknown rather than a clean empty tenant' {
        $overrides['/policies$']={Get-FixtureReply $null 403}
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Listing | Should -Be HTTP403
        ($null -eq $r.Policies) | Should -BeTrue
        ($null -eq $r.Reference404s) | Should -BeTrue
        $trace.Count | Should -Be 1
    }
    It 'does not accept an invalid object or a redirected response as a positive' {
        $overrides['^users/']={Get-FixtureReply @{id=Get-FixtureKey 99}}
        $overrides['^groups/']={@{FinalUri='https://other.invalid';Status=200;Body=@{id=Get-FixtureKey 171}}}
        $r=(Read-Fixture).Result
        $r.Unverified | Should -Be 2
        $r.Result | Should -Be PARTIAL
        ($null -eq $r.ResolvedExcludedUsers) | Should -BeTrue
    }
    It 'requires page two and keeps confirmed positives if its continuation is <_>' -ForEach 'valid','missing','duplicate','cycle','other','short' {
        $mode=$_
        $firstActivity=Get-FixtureActivity
        $overrides['^auditLogs/']={
            param($uri)
            if ($uri -notmatch 'skiptoken') {
                return Get-FixtureReply @{value=@($firstActivity);'@odata.count'=2;'@odata.nextLink'=$uri+'&$skiptoken=opaque'}
            }
            switch ($mode) {
                missing { return Get-FixtureReply $null 403 }
                duplicate { return Get-FixtureReply @{value=@($firstActivity)} }
                cycle { return Get-FixtureReply @{value=@();'@odata.nextLink'=$uri} }
                other { return Get-FixtureReply @{value=@();'@odata.nextLink'=$uri.Replace('.com/','.invalid/')} }
                short { return Get-FixtureReply @{value=@()} }
            }
            Get-FixtureReply @{value=@((Get-FixtureActivity 'Restore group' '2025-01-01T00:00:00Z'))}
        }
        $r=(Read-Fixture).Result
        @($trace -match '/auditLogs/').Count | Should -Be 2
        if ($mode -eq 'valid') { $r.Result | Should -Be COMPLETE }
        else {
            $r.Result | Should -Be PARTIAL
            $r.Issues[0].Evidence.ObservedEvents | Should -Be 1
            $r.Issues[0].State | Should -Not -Be LikelyOrphan
        }
    }
    It 'stops before the 101st page' {
        $overrides['/policies$']={ Get-FixtureReply @{value=@();'@odata.nextLink'=(Get-CaRoute List)+'&$skiptoken='+$trace.Count} }
        (Read-Fixture).Result.Listing | Should -Be PageLimit
        $trace.Count | Should -Be 100
    }
    It 'T5 protects the missing group against 300 users' {
        $rules[0].conditions.users.excludeUsers=@(1..300 | ForEach-Object {Get-FixtureKey $_})
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Unattempted | Should -Be 55
        $r.Unverified | Should -Be 0
        $r.Omitted.User | Should -Be 55
        $trace.Count | Should -Be 250
        @($trace -match '/directory/deletedItems/').Count | Should -Be 1
        @($trace -match '/directoryAudits').Count | Should -Be 1
        @($trace -match '/policies/').Count | Should -Be 1
        $r.Issues[0].State | Should -Be LikelyOrphan
    }
    It 'reserves rechecks and first pages before additional history pulls' {
        $script:rules=@(1..65 | ForEach-Object {
            $p=Get-FixturePolicy (1000+$_)
            $p.conditions.users.excludeGroups=@(Get-FixtureKey (100+$_))
            $p.conditions.users.excludeUsers=@()
            $p
        })
        $overrides['^auditLogs/']={ param($url) Get-FixtureReply @{value=@();'@odata.nextLink'=$url+'&$skiptoken=more'} }
        $r=(Read-Fixture).Result
        $trace.Count | Should -Be 250
        @($trace -match '/policies/').Count | Should -Be 65
        @($trace -match 'skiptoken').Count | Should -Be 0
        $r.Omitted.History | Should -BeGreaterThan 0
        $r.Result | Should -Be PARTIAL
    }
    It 'T6 retries only the permitted statuses, <Code>' -ForEach @(
        @{Code=429;Attempts=3},@{Code=503;Attempts=3},@{Code=302;Attempts=1},@{Code=401;Attempts=1},@{Code=403;Attempts=1},@{Code=404;Attempts=1}
    ) {
        $overrides['/policies$']={Get-FixtureReply $null $Code}
        $r=(Read-Fixture).Result
        $r.Coverage.Attempts | Should -Be $Attempts
        $r.Coverage.Retries | Should -Be ($Attempts-1)
        if ($Attempts -eq 3) { $time.Waits | Should -Be @(2,4) }
        if ($Code -eq 429) { $r.Coverage.Stop | Should -Be Throttled }
    }
    It 'defers long delays and uses the actual remaining time for <_>' -ForEach 16,15,2 {
        $delay=$_
        if ($delay -eq 2) { $time.Seconds=284 }
        $overrides['/policies$']={ Get-FixtureReply -Body $null -Status 429 -Delay $delay }
        $r=(Read-Fixture).Result
        if ($delay -eq 15) { $time.Waits | Should -Be @(15,15); $r.Coverage.Attempts | Should -Be 3 }
        else { $r.Coverage.Stop | Should -Be Deferred; $time.Waits.Count | Should -Be 0; $r.Coverage.Attempts | Should -Be 1 }
    }
}

Describe 'Isolated consultant command' -Tag Worker {
    BeforeAll {
        $app="$TestDrive/app"
        $package="$TestDrive/synthetic"
        foreach ($dir in "$app/tools","$app/modules",$package) { $null=New-Item $dir -ItemType Directory }
        $cmd="$app/tools/Invoke-CaReferenceDiagnostic.ps1"
        $config=@{TenantId=Get-FixtureKey 500;ClientId=Get-FixtureKey 501;CertificateThumbprint=('A'*40)}
        $config | ConvertTo-Json | Set-Content "$package/LOA-Connection.json"
        foreach ($name in 'Helpers','CaConsultantDiagnostics') { Copy-Item "$root/modules/$name.psm1" "$app/modules" }
        $source=Get-Content $tool -Raw
        $import='Import-Module Microsoft.Graph.Authentication -RequiredVersion 2.36.1 -ErrorAction Stop -WarningAction SilentlyContinue'
        if (!$source.Contains($import)) { throw 'SDK boundary changed' }
        $source.Replace($import,'Import-Module (Join-Path $repo "modules/Fake.psm1") -Global -ErrorAction Stop') | Set-Content $cmd
        # A local module in the disposable worker. Neither genuine authentication nor an SDK request is available.
        @'
$script:context=$null
function Connect-MgGraph {
    param($ClientId,$TenantId,$CertificateThumbprint,$ContextScope,$Environment,[switch]$NoWelcome)
    if ($ContextScope -ne 'Process' -or $Environment -ne 'Global' -or !$NoWelcome -or $CertificateThumbprint -ne ('A'*40)) { throw 'PRIVATE-CONNECT' }
    $script:context=@{ClientId=$ClientId;TenantId=$TenantId;Environment=$Environment;ContextScope=$ContextScope;AuthType='AppOnly'}
    if ($env:CA_TEST -eq 'tenant') { $script:context.TenantId='PRIVATE-TENANT' }
    if ($env:CA_TEST -eq 'client') { $script:context.ClientId='PRIVATE-CLIENT' }
    if ($env:CA_TEST -eq 'auth') { $script:context.AuthType='Delegated' }
    if ($env:CA_TEST -eq 'scope') { $script:context.ContextScope='CurrentUser' }
    if ($env:CA_TEST -eq 'cloud') { $script:context.Environment='Elsewhere' }
}
function Get-MgContext {
    if ($env:CA_TEST -eq 'existing') { return @{AuthType='Delegated'} }
    $script:context
}
function Get-MgEnvironment {
    param($Name)
    @{Name=$Name;GraphEndpoint=$(if ($env:CA_TEST -eq 'origin') {'https://other.invalid'} else {'https://graph.microsoft.com'})}
}
function Disconnect-MgGraph {
    if ($env:CA_TEST -in 'cleanup','orphan-cleanup') { throw 'PRIVATE-CLEANUP' }
    if ($env:CA_TEST -ne 'stale') { $script:context=$null }
}
function Invoke-MgGraphRequest {
    param($Method,$Uri,$OutputType)
    if ($Method -ne 'GET' -or $OutputType -ne 'HttpResponseMessage' -or $Uri -notlike 'https://graph.microsoft.com/v1.0/*') { throw 'Unexpected request' }
    if ($env:CA_TEST -in 'tenant','client','auth','scope','cloud','origin','existing') {
        Set-Content "$PSScriptRoot/unexpected.txt" 'dispatch'
    }
    if ($env:CA_TEST -eq 'hang') {
        $PID | Set-Content "$PSScriptRoot/blocked.txt"
        Start-Sleep -Seconds 60
    }
    Write-Verbose 'PRIVATE-VERBOSE' -Verbose
    Write-Information 'PRIVATE-INFO' -InformationAction Continue
    Write-Warning 'PRIVATE-WARNING'
    Write-Debug 'PRIVATE-DEBUG' -Debug:$false
    if ($env:CA_TEST -eq 'redirect') { $Uri='https://other.invalid/' }
    $r=[Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::OK)
    $r.RequestMessage=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get,$Uri)
    $r.Content=[Net.Http.StringContent]::new('{"value":[]}')
    if ($env:CA_TEST -in 'orphan','orphan-cleanup') {
        function Get-FixtureKey([int]$n) { [guid]::new($n,0,0,[byte[]]::new(8)).ToString() }
        $list=@(foreach ($n in 1..10) {
            $users=@{includeUsers=@('All')}
            if ($n -eq 1) { $users.excludeUsers=@(Get-FixtureKey 1); $users.excludeGroups=@(Get-FixtureKey 171) }
            @{id=Get-FixtureKey (1000+$n);displayName='PRIVATE-LABEL';state=$(if ($n -le 4) {'enabled'} else {'disabled'})
              conditions=@{users=$users}}
        })
        $body=switch -Wildcard (([uri]$Uri).AbsolutePath) {
            '*/policies' { @{value=$list} }
            '*/policies/*' { $list[0] }
            '*/users/*' { @{id=Get-FixtureKey 1} }
            '*/directoryAudits' { @{value=@()} }
            default { $r.StatusCode=[Net.HttpStatusCode]::NotFound; @{error='PRIVATE'} }
        }
        $r.Content=[Net.Http.StringContent]::new(($body | ConvertTo-Json -Depth 10 -Compress))
    }
    if ($env:CA_TEST -eq 'error') { Write-Error 'PRIVATE-ERROR' -ErrorAction Continue }
    if ($env:CA_TEST -eq 'denied') {
        $r.StatusCode=[Net.HttpStatusCode]::Forbidden
        throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('PRIVATE-BODY',$r)
    }
    $r
}
Export-ModuleMember -Function *-Mg*
'@ | Set-Content "$app/modules/Fake.psm1"
        function Invoke-OfflineCommand([string]$Case,[string[]]$Options) {
            $psi=[Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh'))
            $psi.UseShellExecute=$false
            $psi.WorkingDirectory=$package
            $psi.RedirectStandardOutput=$true
            $psi.RedirectStandardError=$true
            $psi.Environment['CA_TEST']=$Case
            $psi.Environment['PSModulePath']=Join-Path $PSHOME 'Modules'
            foreach ($arg in @('-NoProfile','-NonInteractive','-File',$cmd,'-DevPackage',$package)+$Options) { $psi.ArgumentList.Add($arg) }
            $child=[Diagnostics.Process]::Start($psi)
            try {
                $out=$child.StandardOutput.ReadToEndAsync()
                $err=$child.StandardError.ReadToEndAsync()
                if (!$child.WaitForExit(20000)) { $child.Kill($true); throw 'Child timeout' }
                @{Text=$out.Result+$err.Result;Code=$child.ExitCode}
            } finally { $child.Dispose() }
        }
    }
    It 'T8 blocks private output under native redirection and rejects invalid flag combinations' {
        foreach ($argsList in @(@('-Live','-ShowPrivate'),@('-CheckOnly','-ShowPrivate'),@('-Live','-PolicyAlias','P001'))) {
            $row=Invoke-OfflineCommand orphan $argsList
            $row.Code | Should -Be 1
            $row.Text.Trim() | Should -BeExactly 'FAIL. The reference check could not be completed safely.'
        }
    }
    It 'T8 warns before showing only allowed details and discloses nothing on cleanup failure' {
        $original=Get-Content $cmd -Raw
        try {
            # Simulate the console predicate only in this test's disposable fake-SDK copy.
            $original.Replace('$Host.Name -eq ''ConsoleHost''','return $true; $Host.Name -eq ''ConsoleHost''') | Set-Content $cmd
            $opts=@('-Live','-ShowPrivate','-PolicyAlias','P001')
            $row=Invoke-OfflineCommand orphan $opts
            $row.Code | Should -Be 0 -Because $row.Text
            $row.Text | Should -Match '(?s)Disconnect confirmed.*Sensitive details.*unrecorded console.*Transcripts.*PRIVATE-LABEL.*Exclude direct Group.*excludeUsers'
            $row.Text | Should -Not -Match 'PRIVATE-(ACTOR|BODY|ERROR|WARNING|DEBUG|VERBOSE|CLEANUP)|https'
            $row.Text.Split('Sensitive details')[0] | Should -Not -Match 'PRIVATE|[a-f0-9]{8}-'
            $row.Text | Should -Match (Get-FixtureKey 171)
            $row.Text | Should -Match (Get-FixtureKey 1)
            $row=Invoke-OfflineCommand orphan @('-Live','-ShowPrivate')
            $row.Code | Should -Be 0
            $row.Text | Should -Not -Match (Get-FixtureKey 1)
            foreach ($mode in 'orphan-cleanup','stale') {
                $row=Invoke-OfflineCommand $mode $opts
                $row.Code | Should -Be 1
                $row.Text.Trim() | Should -BeExactly 'FAIL. The reference check could not be completed safely.'
            }
            $row=Invoke-OfflineCommand orphan @('-Live','-ShowPrivate','-PolicyAlias','P002')
            $row.Code | Should -Be 1
            $row.Text | Should -Not -Match 'PRIVATE|[a-f0-9]{8}-'
            @(Get-ChildItem -LiteralPath $package -Force).Count | Should -Be 1
            @(Get-ChildItem $app -File -Recurse -Filter '*.log').Count | Should -Be 0
        } finally { Set-Content $cmd $original -NoNewline }
    }
    It 'T8 defaults to offline with no local history' {
        foreach ($flag in 'default','check') {
            $opts=if ($flag -eq 'check') { '-CheckOnly' }
            $row=Invoke-OfflineCommand existing @($opts | Where-Object {$_})
            $row.Code | Should -Be 0
            $row.Text | Should -Match 'OFFLINE_OK.*No connection.*requests 0'
        }
        { Read-CaConfiguration "$TestDrive/missing" } | Should -Throw
        $configFile="$TestDrive/LOA-Connection.json"
        '{"TenantId":"PRIVATE"}' | Set-Content $configFile
        { Read-CaConfiguration $TestDrive } | Should -Throw
    }
    It 'T8 rejects <_> without leaking data or contacting the wrong directory' -ForEach 'tenant','client','auth','scope','cloud','origin','existing','cleanup','stale' {
        $row=Invoke-OfflineCommand $_ @('-Live')
        $row.Code | Should -Be 1
        $row.Text.Trim() | Should -BeExactly 'FAIL. The reference check could not be completed safely.'
        Test-Path "$app/modules/unexpected.txt" | Should -BeFalse
    }
    It 'T8 verifies the real helper and child protocol with synthetic <Case> data' -ForEach @(
        @{Case='empty';Code=0;Status='COMPLETE'}
        @{Case='denied';Code=2;Status='PARTIAL'}
        @{Case='redirect';Code=2;Status='PARTIAL'}
        @{Case='error';Code=2;Status='PARTIAL'}
    ) {
        $row=Invoke-OfflineCommand $Case @('-Live')
        $row.Code | Should -Be $Code -Because $row.Text
        $row.Text | Should -Not -Match 'PRIVATE|https|[a-f0-9]{8}-'
        $row.Text | Should -Match $Status
        if ($Case -eq 'denied') { $row.Text | Should -Match 'HTTP403' }
        @(Get-ChildItem -LiteralPath $package -Force).Count | Should -Be 1
        @(Get-ChildItem $app -File -Recurse -Filter '*.log').Count | Should -Be 0
    }
    It 'replays the ten-policy shape through a fresh process without prior reports or identifiers in the summary' {
        $row=Invoke-OfflineCommand orphan @('-Live')
        $row.Code | Should -Be 0
        $row.Text | Should -Not -Match 'PRIVATE|[a-f0-9]{8}-|https|@'
        $row.Text | Should -Match 'COMPLETE.*direct'
        $row.Text | Should -Match 'Policies 10, enabled 4'
        $row.Text | Should -Match 'Likely orphaned group reference'
        $row.Text | Should -Match 'Policy rechecks 1'
        $row.Text | Should -Match 'Attempts 6'
        $row.Text | Should -Match 'Disconnect confirmed'
        $row.Text | Should -Match 'Excluded users 1, resolved 1, excluded groups 1'
        $row.Text | Should -Match 'Policies with a 404 1, enabled 1'
        $row.Text | Should -Match 'P001 enabled Exclude direct.*Confirmed'
        $row.Text | Should -Match 'deletes 0, hard deletes 0, restores 0'
    }
    It 'T6 interrupts a blocked synthetic adapter, leaving neither a worker nor a disconnect claim' {
        $prior=$env:CA_TEST
        $env:CA_TEST='hang'
        $timer=[Diagnostics.Stopwatch]::StartNew()
        try {
            $answer=Invoke-CaSupervisedWorker -Package $package -ToolPath $cmd -Start ([Diagnostics.Stopwatch]::GetTimestamp()) -DeadlineMs 5500
        } finally { $env:CA_TEST=$prior }
        $answer.Reason | Should -Be UnverifiedCleanup
        $answer.Disconnected | Should -BeFalse
        $timer.ElapsedMilliseconds | Should -BeLessThan 5500
        $worker=[int](Get-Content "$app/modules/blocked.txt")
        Get-Process -Id $worker -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Conservative scan boundaries' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'releases unused capacity for groups beyond the initial reserve' {
        $rules[0].conditions.users.excludeGroups=@(1..215 | ForEach-Object {Get-FixtureKey $_})
        $overrides['^groups/']={
            param($url,$id) $null=$url;
            if ($id -eq (Get-FixtureKey 210)) { return Get-FixtureReply $null 404 }
            Get-FixtureReply @{id=$id}
        }
        $r=(Read-Fixture).Result
        $r.Result | Should -Be COMPLETE
        $r.MissingObjects | Should -Be 1
        $r.Issues[0].State | Should -Be LikelyOrphan
        $r.Rechecks | Should -Be 1
        $trace.Count | Should -Be 220
    }
    It 'never converts an incomplete listing into verified absence on a broken page two' {
        $overrides['/policies$']={
            param($uri)
            if ($uri -match 'skiptoken') { return Get-FixtureReply $null 403 }
            Get-FixtureReply @{value=$rules;'@odata.nextLink'=$uri+'&$skiptoken=PRIVATE'}
        }
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Policies | Should -Be 1
        $r.InventoryComplete | Should -BeFalse
        $r.Issues[0].State | Should -Be Unresolved
        $r.Issues[0].Evidence.Active | Should -Be HTTP404
        $trace.Count | Should -Be 7
    }
    It 'recognises interruption during a single call, even on a final page' {
        $overrides['/policies$']={ $time.Seconds=286; Get-FixtureReply @{value=@()} }
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Coverage.Stop | Should -Be Deadline
    }
    It 'reports repeated policy keys and mixed or malformed selectors as incomplete' {
        $rules+=Get-FixturePolicy
        $r=(Read-Fixture).Result
        $r.Listing | Should -Be Invalid
        $r.Issues[0].State | Should -Not -Be LikelyOrphan
    }
    It 'rejects a repeated audit key and a changed audit filter before another dispatch' {
        $overrides['^auditLogs/']={param($uri) Get-FixtureReply @{value=@();'@odata.nextLink'=$uri.Replace((Get-FixtureKey 171),(Get-FixtureKey 172))+'&$skiptoken=token'}}
        $r=(Read-Fixture).Result
        @($trace -match 'auditLogs').Count | Should -Be 1
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].Evidence.History | Should -Be Invalid
    }
}

Describe 'Follow-up evidence controls' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'counts one shared excluded user separately from its uses' {
        $rules+=Get-FixturePolicy 1001
        $r=(Read-Fixture).Result
        $r.ExcludedUsers | Should -Be 1
        $r.ResolvedExcludedUsers | Should -Be 1
        $r.ExcludedGroups | Should -Be 1
        $r.Reference404s | Should -Be 2
    }
    It 'records a historical deletion separately from limited empty history' {
        $script:events=@(Get-FixtureActivity)
        $r=(Read-Fixture).Result
        $r.Issues[0].State | Should -Be HistoricalDeletion
        $r.Issues[0].Evidence.Deletes | Should -Be 1
    }
    It 'withholds a deleted-object finding after contradictory hard-delete evidence' {
        $script:events=@(Get-FixtureActivity 'Hard Delete group')
        $overrides['^directory/deletedItems/']={param($url,$id) $null=$url; Get-FixtureReply @{id=$id;'@odata.type'='#microsoft.graph.group'}}
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].State | Should -Be Conflict
    }
    It 'rejects a first-page count mismatch' {
        $overrides['/policies$']={Get-FixtureReply @{value=$rules;'@odata.count'=2}}
        $r=(Read-Fixture).Result
        $r.Result | Should -Be PARTIAL
        $r.Issues[0].State | Should -Be Unresolved
    }
    It 'accepts equivalent query encoding but rejects new routes, keys and parameters' {
        $wanted=Get-CaRoute Audit (Get-FixtureKey 1)
        $encoded=$wanted.Replace('$filter','%24filter').Replace('%2F','/').Replace('%20','+')
        Test-CaResponseUri $wanted ([uri]$encoded) | Should -BeTrue
        Test-CaResponseUri $wanted ([uri]($encoded+'&$top=100')) | Should -BeFalse
        Test-CaResponseUri $wanted ([uri]$encoded.Replace((Get-FixtureKey 1),(Get-FixtureKey 2))) | Should -BeFalse
        Test-CaResponseUri $wanted ([uri]$encoded.Replace('.com/','.com:444/')) | Should -BeFalse
    }
    It 'does not retry a date later than the allowed delay and never changes the helper request options' {
        Import-Module "$root/modules/Helpers.psm1" -DisableNameChecking -Force
        $script:opts=@{}
        function Invoke-GraphWithRetry {
            param($Method,$Uri,$OutputType,$MaxRetries,[switch]$RedactRequest)
            $script:opts=$PSBoundParameters
            $r=[Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::TooManyRequests)
            $r.RequestMessage=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get,$Uri)
            $r.Headers.RetryAfter=[Net.Http.Headers.RetryConditionHeaderValue]::new([datetimeoffset]::UtcNow.AddMinutes(2))
            $r
        }
        $r=Invoke-CaRead ${function:Invoke-CaSdkRead} $budget List
        $r.State | Should -Be HTTP429
        $budget.Stop | Should -Be Deferred
        $budget.Attempts | Should -Be 1
        $opts.Method | Should -BeExactly GET
        $opts.RedactRequest | Should -BeTrue
        $opts.MaxRetries | Should -Be 0
    }
}

Describe 'Consultant presentation' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'gives one action for a shared cause and distinguishes no retained event from proof' {
        $script:rules+=@(Get-FixturePolicy 1001 disabled)
        $r=Read-Fixture
        $text=(Format-LoaCaReferenceSummary $r.Result *>&1) -join "\n"
        $text | Should -Match 'C001.*Likely orphaned group reference'
        $text | Should -Match 'P002 disabled Exclude direct'
        $text | Should -Match 'No matching event was found in the records available to this check\. Earlier activity may be outside retention\.'
        $text | Should -Match 'Review links unavailable'
        $text | Should -Not -Match 'PRIVATE|[0-9a-f]{8}-|EUR|\u20ac|purged|P003|@'
        [regex]::Matches($text,'Next check').Count | Should -Be 1
    }
    It 'labels incomplete rechecks even with a matching deleted group' {
        $overrides['^directory/deletedItems/']={param($uri,$id) if ($uri) { Get-FixtureReply @{id=$id;'@odata.type'='#microsoft.graph.group'} } }
        $overrides['/policies/']={ Get-FixtureReply $null 403 }
        $text=(Format-LoaCaReferenceSummary (Read-Fixture).Result) -join ' '
        $text | Should -Match 'Group found in deleted objects\. Incomplete evidence\.'
        $text | Should -Match 'recheck HTTP403'
        $text | Should -Not -Match 'orphan'
    }
    It 'keeps failed history unknown and identifies the operation' {
        $overrides['^auditLogs']={ Get-FixtureReply $null 403 }
        $text=(Format-LoaCaReferenceSummary (Read-Fixture).Result) -join ' '
        $text | Should -Match 'PARTIAL.*history HTTP403'
        $text | Should -Not -Match 'orphan|No matching event|deletes 0'
    }
    It 'retains a dated deletion and restore in the private view and withholds an orphan label' {
        $script:events=@((Get-FixtureActivity),(Get-FixtureActivity 'Restore group' '2026-01-02T10:00:00Z'))
        $r=Read-Fixture
        $text=(Format-LoaCaReferenceSummary $r.Result *>&1) -join ' '
        $text | Should -Match 'Conflicting evidence.*restores 1'
        $text | Should -Not -Match 'orphan|PRIVATE'
        $local=(Format-CaPrivateView $r.Scan *>&1) -join ' '
        $local | Should -Match 'Delete group.*2026-01-01.*PRIVATE-HISTORY.*Restore group.*2026-01-02'
        $local | Should -Not -Match 'PRIVATE-ACTOR'
    }
    It 'limits the selected private view to allowed fields and six assignment arrays' {
        $rules[0].displayName="Allowed"+[char]27+[char]10+[char]0x202e+('Z'*260)
        $other=Get-FixturePolicy 1001
        $other.displayName='UNRELATED'
        $other.conditions.users.Remove('excludeGroups')
        $script:rules+=@($other)
        $r=Read-Fixture
        $local=(Format-CaPrivateView $r.Scan P001 *>&1) -join ' '
        $local | Should -Match 'Allowed'
        $local | Should -Not -Match 'Z{130}|UNRELATED|[\x00-\x1f\u202e]'
        $local | Should -Match (Get-FixtureKey 171)
        $local | Should -Match (Get-FixtureKey 1000)
        $local | Should -Match (Get-FixtureKey 1)
        foreach ($field in 'includeUsers','includeGroups','includeRoles','excludeUsers','excludeGroups','excludeRoles') {
            $local | Should -Match $field
        }
        { Format-CaPrivateView $r.Scan P002 } | Should -Throw
        $plain=(Format-CaPrivateView $r.Scan) -join ' '
        $plain | Should -Not -Match (Get-FixtureKey 1)
    }
    It 'suppresses unsafe labels and malformed assignment values in private mode' {
        $rules[0].displayName='PRIVATE@INVALID'
        $r=Read-Fixture
        $p=$r.Scan.Policies.Values | Select-Object -First 1
        $p.Fields.includeUsers+=@('PRIVATE-CREDENTIAL')
        $p.Fields.excludeRoles=@('PRIVATE-ERROR')
        $local=(Format-CaPrivateView $r.Scan P001 *>&1) -join ' '
        $local | Should -Not -Match 'PRIVATE|@'
    }
}

Describe 'Diagnostic scope and incomplete policies' {
    BeforeEach { Initialize-FixtureDirectory }
    It 'states what the standalone scan cannot verify' {
        $summary=Format-LoaCaReferenceSummary (Read-Fixture).Result
        ($summary -join ' ') | Should -Match 'Role membership, application targets and effective access are outside this check'
    }
    It 'identifies a malformed policy with a usable reference without passing through raw fields' {
        $rules[0].conditions.users.includeUsers=@('All','PRIVATE@INVALID')
        $r=Read-Fixture
        $r.Result.Result | Should -Be PARTIAL
        $local=(Format-CaPrivateView $r.Scan P001 *>&1) -join ' '
        $local | Should -Match '\[invalid policy\]'
        $local | Should -Match (Get-FixtureKey 171)
        $local | Should -Not -Match 'PRIVATE@INVALID'
        ($r.Result.Issues | ConvertTo-Json -Depth 10) | Should -Not -Match 'PRIVATE|[a-f0-9]{8}-'
    }
}
