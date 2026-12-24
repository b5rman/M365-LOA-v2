#Requires -Version 7.7
<#
.SYNOPSIS
    Check direct Conditional Access directory references from a consultant checkout.
.DESCRIPTION
    Offline unless -Live is explicit. Uses a fresh certificate-based process context.
    No prior reports, membership expansion, writes or consent requests.
#>
[CmdletBinding()]
param([string]$DevPackage,[switch]$CheckOnly,[switch]$Live,[switch]$ShowPrivate,[string]$PolicyAlias)

$caStart=[Diagnostics.Stopwatch]::GetTimestamp()

function ConvertTo-CaDirectoryKey($Value) {
    $id=[guid]::Empty
    if ($Value -is [string] -and $Value.Length -eq 36 -and
        [guid]::TryParseExact($Value,'D',[ref]$id) -and $id -ne [guid]::Empty) { $id.ToString('D') }
}

function Get-CaScanBudget {
    param([scriptblock]$Clock,[scriptblock]$Wait={param($seconds) Start-Sleep -Seconds $seconds})
    if (!$Clock) {
        $started=[Diagnostics.Stopwatch]::GetTimestamp()
        $Clock={ [Diagnostics.Stopwatch]::GetElapsedTime($started).TotalSeconds }.GetNewClosure()
    }
    @{Clock=$Clock;Wait=$Wait;Logical=0;Attempts=0;Retries=0;Stop='';Limit=250;Until=285}
}

# Generate routes from typed inputs, never from response text.
function Get-CaRoute($Kind,$Key) {
    $base='https://graph.microsoft.com/v1.0'
    if ($Kind -eq 'List') { return "$base/identity/conditionalAccess/policies"+'?$top=200' }
    $id=ConvertTo-CaDirectoryKey $Key
    if (!$id) { throw 'Invalid key' }
    switch ($Kind) {
        Policy { "$base/identity/conditionalAccess/policies/$id" }
        Group { "$base/groups/$id"+'?$select=id' }
        User { "$base/users/$id"+'?$select=id' }
        Role { "$base/directoryRoleTemplates/$id" }
        Deleted { "$base/directory/deletedItems/$id" }
        Audit {
            $filter=[uri]::EscapeDataString("targetResources/any(t:t/id eq '$id')")
            "$base/auditLogs/directoryAudits"+'?$filter='+$filter+'&$top=100'
        }
        default { throw 'Invalid operation' }
    }
}

function Get-CaContinuationToken($Uri,$First) {
    if ($Uri -isnot [string] -or $Uri.Length -gt 16384 -or $Uri -match '[\s#\\]|%(?![\da-f]{2})') { throw 'Bad link' }
    $path,$query=$Uri -split '\?',2
    $expected,$contract=$First -split '\?',2
    if ($path -cne $expected) { throw 'Bad route' }
    $required=@{}
    foreach ($pair in $contract.Split('&')) {
        $name,$value=$pair -split '=',2
        $required[$name]=[uri]::UnescapeDataString($value)
    }
    $token=$null
    foreach ($pair in $query.Split('&')) {
        $name,$value=$pair -split '=',2
        $name=[uri]::UnescapeDataString($name)
        $value=[uri]::UnescapeDataString($value)
        if ($name -eq '$skiptoken' -and !$token -and $value -match '^[^\s\p{C}]+$') {
            $token=$value
        } elseif ($required.ContainsKey($name) -and $required[$name] -ceq $value) {
            $required.Remove($name)
        } else { throw 'Unexpected query' }
    }
    if (!$token -or $required.Count) { throw 'Incomplete continuation' }
    $token
}

function Invoke-CaRead {
    param($Request,$Budget,$Kind,$Key,[string]$Method='GET',$Next)
    if ($Method -cne 'GET') { throw 'Read-only adapter' }
    $uri=Get-CaRoute $Kind $Key
    if ($null -ne $Next) {
        if ($Kind -notin 'List','Audit') { throw 'Unexpected paging' }
        $null=Get-CaContinuationToken $Next $uri
        $uri=$Next
    }
    if ($Budget.Stop -or $Budget.Logical -ge $Budget.Limit) { return @{State='NotAttempted'} }
    $Budget.Logical++
    for ($retry=0; $retry -le 2; $retry++) {
        if ((& $Budget.Clock) -ge $Budget.Until) {
            $Budget.Stop='Deadline'
            if (!$retry) { $Budget.Logical--; return @{State='NotAttempted'} }
            return $failed
        }
        $Budget.Attempts++
        if ($retry) { $Budget.Retries++ }
        try { $reply=& $Request 'GET' $uri }
        catch { return @{State='Failed'} }
        finally {
            if ((& $Budget.Clock) -ge $Budget.Until) { $Budget.Stop='Deadline' }
        }
        if ($reply -isnot [Collections.IDictionary] -or $reply.Status -isnot [int] -or
            ($reply.FinalUri -and $reply.FinalUri -cne $uri)) { return @{State='Invalid'} }
        $status=$reply.Status
        if ($status -eq 200) { return @{State='OK';Body=$reply.Body} }
        $failed=@{State=$(if ($status -in 300..599) {"HTTP$status"} else {'Invalid'})}
        if ($Budget.Stop -or ($status -ne 429 -and ($status -lt 500 -or $status -gt 599))) { return $failed }
        if ($retry -eq 2) {
            if ($status -eq 429) { $Budget.Stop='Throttled' }
            return $failed
        }
        $delay=if ($reply.Delay -gt 0) { $reply.Delay } else { 2*($retry+1) }
        if ($delay -gt 15 -or ((& $Budget.Clock)+$delay) -ge $Budget.Until) {
            $Budget.Stop='Deferred'
            return $failed
        }
        & $Budget.Wait $delay
    }
}

function Get-CaListState($Kind,$Key) {
    @{Kind=$Kind;Key=$Key;State='NotAttempted';Items=[Collections.Generic.List[object]]::new()
      Seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      Tokens=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      Pages=0;Next=$null;Total=$null}
}

function Read-CaPage($List,$Request,$Budget) {
    $r=Invoke-CaRead -Request $Request -Budget $Budget -Kind $List.Kind -Key $List.Key -Next $List.Next
    if ($r.State -ne 'OK') {
        $List.State=if ($List.Pages -and $r.State -eq 'NotAttempted') {'Incomplete'} else {$r.State}
        return
    }
    $List.Pages++
    $List.State='Invalid'
    $page=$r.Body
    if ($page -isnot [Collections.IDictionary] -or $page.value -isnot [Collections.IList]) { return }
    if ($page.Contains('@odata.count')) {
        $total=$page['@odata.count']
        if (($total -isnot [int] -and $total -isnot [long]) -or $total -lt 0 -or
            ($null -ne $List.Total -and $List.Total -ne $total)) { return }
        $List.Total=$total
    }
    foreach ($item in $page.value) {
        if ($item -isnot [Collections.IDictionary] -or $item.id -isnot [string] -or !$item.id.Trim()) { return }
        $key=if ($List.Kind -eq 'List') { ConvertTo-CaDirectoryKey $item.id } else { $item.id }
        if (!$key -or !$List.Seen.Add($key)) { return }
        $List.Items.Add($item)
    }
    if ($null -ne $List.Total -and $List.Items.Count -gt $List.Total) { return }
    if (!$page.Contains('@odata.nextLink')) {
        if ($null -eq $List.Total -or $List.Items.Count -eq $List.Total) { $List.State='OK' }
        return
    }
    if ($List.Pages -ge 100) { $List.State='PageLimit'; return }
    $List.Next=$page['@odata.nextLink']
    try { $token=Get-CaContinuationToken $List.Next (Get-CaRoute $List.Kind $List.Key) }
    catch { return }
    if ($List.Tokens.Add($token)) { $List.State='More' }
}

function ConvertTo-CaPolicy($Item) {
    $id=ConvertTo-CaDirectoryKey $Item.id
    $p=@{Id=$id;Name=$Item.displayName;State=$Item.state;Valid=$false;Fields=@{};Workload=$false}
    if (!$id -or $Item.state -isnot [string] -or $Item.state -notin 'enabled','disabled','enabledForReportingButNotEnforced' -or
        $Item.conditions -isnot [Collections.IDictionary]) { return $p }
    $scope=$Item.conditions.users
    if ($null -eq $scope) { $scope=@{} }
    if ($scope -isnot [Collections.IDictionary]) { return $p }
    $valid=$true
    $included=$false
    $hasScope=$false
    # Keep readable references, but an unsupported selector prevents both a
    # complete result and a workload-only classification. Skip OData metadata.
    foreach ($key in $scope.psbase.Keys) {
        if ($key -cmatch '^@odata\.' -or
            $key -cmatch '^(include|exclude)(Users|Groups|Roles|GuestsOrExternalUsers)(\z|@odata\.)') { continue }
        $valid=$false
        $hasScope=$true
    }
    foreach ($side in 'include','exclude') {
        foreach ($type in 'User','Group','Role') {
            $name=$side+$type+'s'
            $values=$scope[$name]
            if ($null -eq $values) { continue }
            if ($values -isnot [Collections.IList]) { $valid=$false; continue }
            $p.Fields[$name]=@($values)
            $seen=@{}
            foreach ($value in $values) {
                $hasScope=$true
                if ($side -eq 'include') { $included=$true }
                if ($value -isnot [string] -or $seen.ContainsKey($value)) { $valid=$false; continue }
                $seen[$value]=$true
                if ($type -eq 'User') {
                    if ($value -eq 'GuestsOrExternalUsers') { continue }
                    if ($side -eq 'include' -and $value -in 'All','None') {
                        if ($values.Count -ne 1) { $valid=$false }
                        continue
                    }
                }
                if (!(ConvertTo-CaDirectoryKey $value)) { $valid=$false }
            }
        }
        $guest=$scope[$side+'GuestsOrExternalUsers']
        if ($null -ne $guest) {
            $hasScope=$true
            if ($side -eq 'include') { $included=$true }
            if ($guest -isnot [Collections.IDictionary] -or $guest.guestOrExternalUserTypes -isnot [string] -or
                !$guest.guestOrExternalUserTypes.Trim()) { $valid=$false; continue }
            foreach ($flag in $guest.guestOrExternalUserTypes.Split(',')) {
                if ($flag.Trim() -notin 'b2bCollaborationGuest','b2bCollaborationMember','b2bDirectConnectUser','internalGuest','serviceProvider','otherExternalUser','none') { $valid=$false }
            }
            $external=$guest.externalTenants
            if ($null -ne $external) {
                if ($external -isnot [Collections.IDictionary] -or $external.membershipKind -notin 'all','enumerated') { $valid=$false }
                elseif ($external.membershipKind -eq 'enumerated') {
                    if ($external.members -isnot [Collections.IList] -or !$external.members.Count) { $valid=$false }
                    foreach ($member in $external.members) { if (!(ConvertTo-CaDirectoryKey $member)) { $valid=$false } }
                }
            }
        }
    }
    if (!$hasScope) {
        $targets=$Item.conditions.clientApplications.includeServicePrincipals
        if ($targets -is [Collections.IList] -and $targets.Count) {
            $p.Workload=$true
            foreach ($target in $targets) {
                if ($target -isnot [string] -or ($target -ne 'ServicePrincipalsInMyTenant' -and !(ConvertTo-CaDirectoryKey $target))) { $valid=$false }
            }
        }
    }
    $p.Valid=$valid -and ($included -or $p.Workload)
    $p
}

function Get-CaObjectRead($Kind,$Key,$Request,$Budget) {
    $r=Invoke-CaRead -Request $Request -Budget $Budget -Kind $Kind -Key $Key
    if ($r.State -ne 'OK') { return $r.State }
    $expected=if ($Kind -eq 'Deleted') {'group'} elseif ($Kind -eq 'Role') {'directoryRoleTemplate'} else {$Kind}
    $item=$r.Body
    if ($item -isnot [Collections.IDictionary] -or (ConvertTo-CaDirectoryKey $item.id) -ne $Key -or
        (($Kind -eq 'Deleted' -or $item.Contains('@odata.type')) -and
         ($item['@odata.type'] -isnot [string] -or $item['@odata.type'] -ne "#microsoft.graph.$expected"))) { return 'Invalid' }
    'OK'
}

function Get-CaHistory($List) {
    $events=[Collections.Generic.List[object]]::new()
    $invalid=$false
    $ambiguous=$false
    $times=@{}
    foreach ($activity in $List.Items) {
        $action=$activity.activityDisplayName
        if ($action -isnot [string] -or !$action.Trim()) { $invalid=$true; continue }
        if ($action -notin 'Delete group','Hard Delete group','Restore group') { continue }
        if ($activity.result -in 'failure','timeout') { continue }
        if ($activity.result -isnot [string] -or $activity.result -ne 'success' -or
            $activity.targetResources -isnot [Collections.IList] -or !$activity.targetResources.Count) { $invalid=$true; continue }
        foreach ($target in $activity.targetResources) {
            if ($target -isnot [Collections.IDictionary] -or $target.id -isnot [string] -or !$target.id) { $invalid=$true; continue }
            if ($target.id -ne $List.Key) { continue }
            if ($target.type -isnot [string] -or $target.type -ne 'Group') { $invalid=$true; continue }
            $time=[datetimeoffset]::MinValue
            $stamp=$activity.activityDateTime
            if ($stamp -isnot [string] -or $stamp -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)$' -or
                ![datetimeoffset]::TryParse($stamp,[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$time)) {
                $invalid=$true; $ambiguous=$true; break
            }
            if ($times.ContainsKey($time.UtcTicks)) { $ambiguous=$true }
            $times[$time.UtcTicks]=$true
            $events.Add(@{Action=$action;Time=$time.UtcDateTime;Name=$target.displayName})
            break
        }
    }
    $ordered=@($events | Sort-Object Time)
    if ($ordered.Count -and $ordered[-1].Action -eq 'Restore group') { $ambiguous=$true }
    @{State=$(if ($invalid) {'Invalid'} else {$List.State});Events=$ordered;Conflict=$ambiguous}
}

function Invoke-LoaCaReferenceScan {
    <#
    .SYNOPSIS
        Collects direct assignment evidence with a bounded, injectable GET adapter.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][scriptblock]$Request,[Parameter(Mandatory)]$Budget)
    $inventory=Get-CaListState List
    $policies=@{}
    $objects=@{}
    $started=[datetime]::UtcNow
    $Budget.Limit=200
    do { Read-CaPage -List $inventory -Request $Request -Budget $Budget } while ($inventory.State -eq 'More')
    foreach ($item in $inventory.Items) {
        $policy=ConvertTo-CaPolicy $item
        $policies[$policy.Id]=$policy
        foreach ($field in $policy.Fields.Keys) {
            $kind=$field.Substring(7,$field.Length-8)
            $direction=if ($field.StartsWith('include')) {'Include'} else {'Exclude'}
            foreach ($value in $policy.Fields[$field]) {
                $key=ConvertTo-CaDirectoryKey $value
                if (!$key) { continue }
                $slot="$kind/$key"
                if (!$objects.ContainsKey($slot)) {
                    $objects[$slot]=@{Id=$key;Kind=$kind;Enabled=$false;Active='NotAttempted';Deleted='Unavailable'
                        History=@{State='Unavailable';Events=@()};Uses=@{}}
                }
                $obj=$objects[$slot]
                if ($policy.State -eq 'enabled') { $obj.Enabled=$true }
                $obj.Uses["$($policy.Id)/$field"]=@{Policy=$policy.Id;Direction=$direction;Field=$field;Recheck='Unavailable'}
            }
        }
    }
    $queue=@($objects.Values | Sort-Object @{Expression={@{Group=0;User=1;Role=2}[$_.Kind]}},@{Expression={!$_.Enabled}},Id)
    $missing=[Collections.Generic.List[object]]::new()
    $affected=@{}
    function Add-MissingGroup($obj) {
        $obj.Deleted='NotAttempted'
        $obj.Pages=Get-CaListState Audit $obj.Id
        $missing.Add($obj)
        foreach ($use in $obj.Uses.Values) {
            $affected[$use.Policy]=$true
            $use.Recheck='NotAttempted'
        }
    }
    foreach ($obj in $queue) {
        if ($Budget.Stop -or $Budget.Logical -ge 200) { break }
        $obj.Active=Get-CaObjectRead -Kind $obj.Kind -Key $obj.Id -Request $Request -Budget $Budget
        if ($obj.Kind -eq 'Group' -and $obj.Active -eq 'HTTP404') { Add-MissingGroup $obj }
    }
    # Keep one slot per policy. Finish initial history reads before paging.
    $Budget.Limit=250-$affected.Count
    foreach ($obj in $missing) {
        $obj.Deleted=Get-CaObjectRead -Kind Deleted -Key $obj.Id -Request $Request -Budget $Budget
        Read-CaPage -List $obj.Pages -Request $Request -Budget $Budget
    }
    foreach ($obj in $missing) {
        while ($obj.Pages.State -eq 'More') { Read-CaPage -List $obj.Pages -Request $Request -Budget $Budget }
        $obj.History=Get-CaHistory $obj.Pages
        $obj.Remove('Pages')
    }
    # Use the remaining balance on any groups beyond the first batch. Keep
    # the policy slots reserved until all their group checks have finished.
    foreach ($obj in $queue) {
        if ($Budget.Stop -or $Budget.Logical -ge $Budget.Limit) { break }
        if ($obj.Kind -ne 'Group' -or $obj.Active -ne 'NotAttempted') { continue }
        $obj.Active=Get-CaObjectRead -Kind Group -Key $obj.Id -Request $Request -Budget $Budget
        if ($obj.Active -ne 'HTTP404') { continue }
        Add-MissingGroup $obj
        $Budget.Limit=250-$affected.Count
        $obj.Deleted=Get-CaObjectRead -Kind Deleted -Key $obj.Id -Request $Request -Budget $Budget
        do { Read-CaPage -List $obj.Pages -Request $Request -Budget $Budget } while ($obj.Pages.State -eq 'More')
        $obj.History=Get-CaHistory $obj.Pages
        $obj.Remove('Pages')
    }
    $rechecks=@($affected.Keys | Sort-Object @{Expression={$policies[$_].State -ne 'enabled'}},{$_})
    $Budget.Limit=250
    $again=@{}
    foreach ($id in $rechecks) {
        $read=Invoke-CaRead -Request $Request -Budget $Budget -Kind Policy -Key $id
        if ($read.State -eq 'OK') {
            $next=if ($read.Body -is [Collections.IDictionary]) { ConvertTo-CaPolicy $read.Body }
            if (!$next.Valid -or $next.Id -ne $id) { $read.State='Invalid' } else { $read.Policy=$next }
        }
        $again[$id]=$read
    }
    foreach ($obj in $missing) {
        foreach ($use in $obj.Uses.Values) {
            $read=$again[$use.Policy]
            $use.Recheck=if ($read.State -eq 'HTTP404') {'Disappeared'}
                elseif ($read.State -ne 'OK') { $read.State }
                elseif ($read.Policy.State -ne $policies[$use.Policy].State -or
                        $obj.Id -notin $read.Policy.Fields[$use.Field]) { 'Changed' }
                else { 'Confirmed' }
        }
    }
    # An unvisited group must not be resolved without reserving its follow-up checks.
    foreach ($obj in $queue) {
        if ($obj.Kind -ne 'Group' -and $obj.Active -eq 'NotAttempted') {
            $obj.Active=Get-CaObjectRead -Kind $obj.Kind -Key $obj.Id -Request $Request -Budget $Budget
        }
    }
    if (!$Budget.Stop -and $Budget.Logical -ge 250 -and
        (@($queue | Where-Object Active -eq NotAttempted).Count -or
         @($missing | Where-Object { $_.Deleted -eq 'NotAttempted' -or $_.History.State -in 'Incomplete','NotAttempted' }).Count -or
         @($again.Values | Where-Object State -eq NotAttempted).Count)) { $Budget.Stop='RequestLimit' }
    @{Started=$started;Finished=[datetime]::UtcNow;Listing=$inventory.State;Policies=$policies;Objects=$queue
      Coverage=@{Logical=$Budget.Logical;Attempts=$Budget.Attempts;Retries=$Budget.Retries;Stop=$Budget.Stop
                 Elapsed=(& $Budget.Clock)}}
}

function Read-CaConfiguration($Package) {
    if (!$Package -or !(Test-Path -LiteralPath $Package -PathType Container)) { throw 'Package' }
    $path=Join-Path $Package 'LOA-Connection.json'
    $config=Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
    if ($config -isnot [Collections.IDictionary] -or !(ConvertTo-CaDirectoryKey $config.TenantId) -or
        !(ConvertTo-CaDirectoryKey $config.ClientId) -or $config.CertificateThumbprint -isnot [string] -or
        $config.CertificateThumbprint -cnotmatch '\A[0-9a-fA-F]{40}\z') { throw 'Configuration' }
    @{TenantId=$config.TenantId;ClientId=$config.ClientId;CertificateThumbprint=$config.CertificateThumbprint}
}

# Validate the response destination exposed by the SDK. It can normalize
# escaping and query order. Never accept a substituted key or query value.
function Test-CaResponseUri([uri]$Expected,[uri]$Actual) {
    if (!$Actual.IsAbsoluteUri -or $Actual.UserInfo -or $Actual.Fragment -or
        $Actual.Scheme -ne 'https' -or $Actual.Host -ne 'graph.microsoft.com' -or
        $Actual.Port -ne 443 -or $Actual.AbsolutePath -cne $Expected.AbsolutePath) { return $false }
    $wanted=@{}
    foreach ($index in 0,1) {
        $address=@($Expected,$Actual)[$index]
        if (!$address.Query) { continue }
        foreach ($part in $address.Query.Substring(1).Split('&')) {
            $key,$value=$part -split '=',2
            $key=[Net.WebUtility]::UrlDecode($key)
            $value=[Net.WebUtility]::UrlDecode($value)
            if ($index -eq 0) {
                if (!$key -or $wanted.ContainsKey($key)) { return $false }
                $wanted[$key]=$value
            } elseif ($wanted.ContainsKey($key) -and $wanted[$key] -ceq $value) {
                $wanted.Remove($key)
            } else { return $false }
        }
    }
    $wanted.Count -eq 0
}

function Invoke-CaSdkRead($Method,$Uri) {
    if ($Method -cne 'GET') { throw 'Read-only adapter' }
    $ErrorActionPreference='Stop'
    $written=[Collections.Generic.List[object]]::new()
    $response=$null
    try {
        try {
            $response=Invoke-GraphWithRetry -Method GET -Uri $Uri -MaxRetries 0 -RedactRequest -OutputType HttpResponseMessage 2>&1 |
                ForEach-Object {
                    if ($_ -is [Management.Automation.ErrorRecord]) { $written.Add($_) } else { $_ }
                }
            if ($written.Count) { throw $written[0] }
        } catch { $response=$_.Exception.Response }
        if ($response -isnot [Net.Http.HttpResponseMessage]) { throw 'Transport' }
        $final=$response.RequestMessage.RequestUri
        if (!$final -or $response.RequestMessage.Method.Method -cne 'GET' -or
            !(Test-CaResponseUri $Uri $final)) { throw 'Unexpected destination' }
        $status=[int]$response.StatusCode
        $delay=Get-GraphRetryAfterDelay -Response $response -Now ([datetime]::UtcNow)
        $body=if ($status -eq 200) {
            $raw=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            ConvertFrom-Json -InputObject $raw -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop
        }
        @{Status=$status;Delay=$delay;Body=$body}
    } finally {
        if ($response -is [Net.Http.HttpResponseMessage]) { $response.Dispose() }
    }
}

function Test-CaPrivateConsole {
    $Host.Name -eq 'ConsoleHost' -and [Environment]::UserInteractive -and
        ![Console]::IsOutputRedirected -and ![Console]::IsInputRedirected
}

function Format-CaPrivateView($Scan,[string]$PolicyAlias) {
    # Never stringify arbitrary directory values, actor objects or errors.
    function ConvertTo-CaDisplayLabel($Value) {
        if ($Value -isnot [string] -or $Value -match '@|://|\\|(?i)\b(bearer|password|token|secret)\b|[A-Za-z0-9_-]{20,}\.') { return '[withheld]' }
        $label=$Value -replace '[\p{C}\p{Zl}\p{Zp}]',' '
        $label.Substring(0,[Math]::Min(120,$label.Length))
    }
    $aliases=@{}
    foreach ($key in $Scan.Policies.Keys | Sort-Object) { $aliases[$key]='P{0:D3}' -f ($aliases.Count+1) }
    $selected=$null
    $number=0
    foreach ($obj in $Scan.Objects | Sort-Object Kind,Id) {
        if ($obj.Active -eq 'OK') { continue }
        $number++
        $included=$false
        foreach ($use in $obj.Uses.Values | Sort-Object Policy,Direction) {
            $id=$use.Policy
            if ($PolicyAlias -and $aliases[$id] -cne $PolicyAlias) { continue }
            $policy=$Scan.Policies[$id]
            $policyState=if ($policy.Valid) { $policy.State } else { '[invalid policy]' }
            $included=$true
            $selected=$policy
            'C{0:D3} {1} {2} | {3} | {4}' -f $number,$aliases[$id],$id,$policyState,(ConvertTo-CaDisplayLabel $policy.Name)
            "  $($use.Direction) direct $($obj.Kind) $($obj.Id) | recheck $($use.Recheck)"
        }
        if (!$included) { continue }
        "  Active $($obj.Active), deleted objects $($obj.Deleted), history $($obj.History.State)."
        foreach ($activity in $obj.History.Events) {
            "  $($activity.Action) $($activity.Time.ToString('u')) | $(ConvertTo-CaDisplayLabel $activity.Name)"
        }
    }
    if (!$PolicyAlias) { return }
    if (!$selected) { throw 'Unavailable policy' }
    'Original assignment arrays from the initial policy read'
    foreach ($field in 'includeUsers','includeGroups','includeRoles','excludeUsers','excludeGroups','excludeRoles') {
        if (!$selected.Fields.ContainsKey($field)) { "$field [absent]"; continue }
        "$field [$($selected.Fields[$field].Count)]"
        foreach ($value in $selected.Fields[$field]) {
            if ($value -is [string] -and ($value -in 'All','None','GuestsOrExternalUsers' -or (ConvertTo-CaDirectoryKey $value))) {
                "  $value"
            } else { '  [withheld]' }
        }
    }
}

function Invoke-CaConnectedScan($Config,$Budget,$Options) {
    $ErrorActionPreference='Stop'
    $ProgressPreference='SilentlyContinue'
    $answer=@{Result='FAIL';Reason='Connection';Disconnected=$false}
    $attempted=$false
    try {
        if (Get-MgContext -ErrorAction Stop) { throw 'Existing context' }
        $cloud=Get-MgEnvironment -Name Global -ErrorAction Stop
        if ($cloud.Name -ne 'Global' -or $cloud.GraphEndpoint -notin 'https://graph.microsoft.com','https://graph.microsoft.com/') { throw 'Environment' }
        if ((& $Budget.Clock) -ge $Budget.Until) { throw 'Startup' }
        $attempted=$true
        Connect-MgGraph @Config -Environment Global -ContextScope Process -NoWelcome -ErrorAction Stop *> $null
        $ctx=Get-MgContext -ErrorAction Stop
        if ($ctx.AuthType -ne 'AppOnly' -or $ctx.ContextScope -ne 'Process' -or $ctx.Environment -ne 'Global' -or
            $ctx.TenantId -ne $Config.TenantId -or $ctx.ClientId -ne $Config.ClientId) { throw 'Context' }
        $answer.Reason='Scan'
        $scan=Invoke-LoaCaReferenceScan -Budget $Budget -Request ${function:Invoke-CaSdkRead}
        $answer=Get-LoaCaReferenceIssue -Scan $scan
    } catch {
        $answer=@{Result='FAIL';Reason=$answer.Reason;Disconnected=$false}
    } finally {
        if ($attempted) {
            try {
                Disconnect-MgGraph -ErrorAction Stop *> $null
                if (Get-MgContext -ErrorAction Stop) { throw 'Context retained' }
                $answer.Disconnected=$true
            } catch { $answer=@{Result='FAIL';Reason='Cleanup';Disconnected=$false} }
        }
    }
    if ($answer.Result -eq 'FAIL' -or !$answer.Disconnected) { return $answer }
    $output=@{Result=$answer.Result;Disconnected=$true;Summary=@(Format-LoaCaReferenceSummary $answer)}
    if ($Options.PrivateView) { $output.Details=@(Format-CaPrivateView $scan $Options.Focus) }
    $output
}

function Invoke-CaWorker($Options) {
    $ErrorActionPreference='Stop'
    $config=Read-CaConfiguration $Options.Package
    $repo=Split-Path $PSScriptRoot
    Import-Module (Join-Path $repo 'modules/Helpers.psm1') -DisableNameChecking -ErrorAction Stop
    Import-Module (Join-Path $repo 'modules/CaConsultantDiagnostics.psm1') -ErrorAction Stop
    Import-Module Microsoft.Graph.Authentication -RequiredVersion 2.36.1 -ErrorAction Stop -WarningAction SilentlyContinue
    $budget=Get-CaScanBudget -Clock { [Diagnostics.Stopwatch]::GetElapsedTime([long]$Options.Start).TotalSeconds }
    Invoke-CaConnectedScan -Config $config -Budget $budget -Options $Options
}

# Only this process is supervised. Its arguments contain no configuration,
# credentials or reference keys. Never forward diagnostics from child streams.
function Invoke-CaSupervisedWorker {
    param($Package,[long]$Start,[string]$ToolPath=$PSCommandPath,[int]$DeadlineMs=300000,[switch]$PrivateView,[string]$Focus)
    $failed=@{Result='FAIL';Reason='Worker';Disconnected=$false}
    $startInfo=[Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh'))
    $startInfo.UseShellExecute=$false
    $startInfo.CreateNoWindow=$true
    $startInfo.RedirectStandardInput=$true
    $startInfo.RedirectStandardOutput=$true
    $startInfo.RedirectStandardError=$true
    $startInfo.StandardInputEncoding=[Text.UTF8Encoding]::new($false)
    $startInfo.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
    $code=@'
$ErrorActionPreference='Stop'
[Console]::InputEncoding=[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
try {
    $options=ConvertFrom-Json -InputObject ([Console]::ReadLine()) -AsHashtable
    . $options.Tool
    $payload=Invoke-CaWorker $options 3>$null 4>$null 5>$null 6>$null
    [Console]::WriteLine((ConvertTo-Json -InputObject $payload -Compress -Depth 15 -WarningAction Stop))
} catch { exit 1 }
'@
    foreach ($arg in '-NoProfile','-NonInteractive','-Command',$code) { $startInfo.ArgumentList.Add($arg) }
    $process=[Diagnostics.Process]::new()
    $process.StartInfo=$startInfo
    $running=$false
    try {
        if (!$process.Start()) { return $failed }
        $running=$true
        $output=$process.StandardOutput.ReadToEndAsync()
        $errors=$process.StandardError.ReadToEndAsync()
        $wire=@{Tool=$ToolPath;Package=$Package;Start=$Start;PrivateView=$PrivateView.IsPresent;Focus=$Focus} | ConvertTo-Json -Compress
        $send=$process.StandardInput.WriteLineAsync($wire)
        $cutoff=$DeadlineMs-[math]::Min(2000,[int]($DeadlineMs/5))
        foreach ($task in $send,$process.WaitForExitAsync(),$output,$errors) {
            $left=[int]($cutoff-[Diagnostics.Stopwatch]::GetElapsedTime($Start).TotalMilliseconds)
            if ($left -le 0 -or !$task.Wait($left)) {
                $failed.Reason='UnverifiedCleanup'
                return $failed
            }
        }
        if ($process.ExitCode -or $errors.Result) { return $failed }
        $answer=ConvertFrom-Json -InputObject $output.Result -AsHashtable -DateKind String -ErrorAction Stop
        if ($answer -isnot [Collections.IDictionary] -or $answer.Result -notin 'COMPLETE','PARTIAL','FAIL' -or
            ($answer.Result -ne 'FAIL' -and $answer.Disconnected -ne $true)) { return $failed }
        $answer
    } catch { $failed }
    finally {
        if ($running -and !$process.HasExited) {
            try {
                $process.Kill()
                $null=$process.WaitForExit([math]::Max(0,[int]($DeadlineMs-100-[Diagnostics.Stopwatch]::GetElapsedTime($Start).TotalMilliseconds)))
            } catch { $null=$_ }
        }
        $process.Dispose()
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }
$ErrorActionPreference='Stop'
try {
    if (($Live -and $CheckOnly) -or ($ShowPrivate -and !$Live)) { throw 'Mode' }
    if ($PSBoundParameters.ContainsKey('PolicyAlias') -and (!$ShowPrivate -or $PolicyAlias -cnotmatch '\AP[0-9]{3,8}\z')) { throw 'Alias' }
    if ($ShowPrivate -and !(Test-CaPrivateConsole)) { throw 'Console' }
    if (!$Live) {
        if ($DevPackage) { $null=Read-CaConfiguration $DevPackage }
        'OFFLINE_OK. No connection. Graph requests 0.'
        exit 0
    }
    if (!$DevPackage) { throw 'Package' }
    $path=(Resolve-Path -LiteralPath $DevPackage -ErrorAction Stop).ProviderPath
    $result=Invoke-CaSupervisedWorker -Package $path -Start $caStart -PrivateView:$ShowPrivate -Focus $PolicyAlias
    if ($result.Result -eq 'FAIL') { throw 'Worker' }
    $result.Summary
    'Disconnect confirmed.'
    if ($ShowPrivate -and $result.Details.Count) {
        if (!(Test-CaPrivateConsole)) { throw 'Console' }
        [Console]::WriteLine('Sensitive details follow. Use a private, unrecorded console. Transcripts, pipes, host recording and screenshots can capture this display.')
        foreach ($line in $result.Details) { [Console]::WriteLine([string]$line) }
    }
    if ($result.Result -eq 'PARTIAL') { exit 2 }
    exit 0
} catch {
    'FAIL. The reference check could not be completed safely.'
    exit 1
}
