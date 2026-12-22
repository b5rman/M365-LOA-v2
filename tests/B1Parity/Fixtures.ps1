# All values are synthetic. IDs and addresses exist only in the worker.
function New-B1Directory {
    param($Shape,[switch]$Readable)
    $d = @{
        Consent=$true; AdminRolesLoaded=$true; AdminRolesComplete=$true; Shape=$Shape
        IncompleteRoleTemplates=@(); IncompleteRoleNames=@()
        Users=@(1..10 | ForEach-Object { "position$_@fixture.invalid" })
        Groups=@{}; ByKey=@{}; Policies=[Collections.Generic.List[hashtable]]::new()
        Requests=[Collections.Generic.List[string]]::new(); Unexpected=[Collections.Generic.List[string]]::new()
        Attempts=@{}; Retries=0; Pages=0
    }
    function Add-Group($Name,$Members,$Mode='OK',$Visibility='Private') {
        $key = ([guid]::new($d.Groups.Count+1,0,0,[byte[]]::new(8))).ToString()
        $group = @{ Key=$key; Name=$Name; Members=$Members; Mode=$Mode; Visibility=$Visibility }
        $d.Groups[$Name]=$group
        $d.ByKey[$key]=$group
    }
    function Add-Policy($Name,$Include,$Exclude=@(),[switch]$Risk,[switch]$All) {
        $scope = @{
            includeGroups=@(foreach($g in $Include){ $d.Groups[$g].Key })
            excludeGroups=@(foreach($g in $Exclude){ $d.Groups[$g].Key })
            includeUsers=@(if($All){ 'All' })
        }
        $conditions=@{ users=$scope }
        if ($Risk) { $conditions.signInRiskLevels=@('high') }
        $d.Policies.Add(@{ id=$Name; state='enabled'; displayName=$Name; conditions=$conditions })
    }
    Add-Group target @(3,4)
    Add-Group exception @(4)
    Add-Group credit @(1)
    Add-Group risk @(5)
    if ($Shape -eq 'Core') {
        Add-Policy Credit credit
        Add-Policy Risk risk -Risk
    } elseif ($Shape -eq 'Matrix') {
        Add-Group included @(1,2,3)
        Add-Group excluded @(3)
        Add-Group nested @(4,5)
        Add-Group parent @(4,5)
        Add-Group empty @() OK $null
        Add-Group failed @() Fail
        Add-Group partial @(1,2) Partial
        Add-Group confirmed @(1,2)
        Add-Policy C01 included excluded
        Add-Policy C02 parent
        Add-Policy C03 @('parent','nested')
        Add-Policy C04 @('included','parent') excluded
        Add-Policy C05 @() parent -All
        Add-Policy C06 empty
        Add-Policy C07 included empty
        Add-Policy C08 failed
        Add-Policy C09 included failed
        Add-Policy C10 included failed
        Add-Policy C10b confirmed
        Add-Policy C11 @() failed -All
        Add-Policy C11b @() -All
        Add-Policy C11c @() -All
        Add-Policy C12 partial
        Add-Policy C12b @() partial -All
        Add-Policy C13 failed excluded
        Add-Policy C14 included
        Add-Policy C14r failed -Risk
    } elseif ($Shape -in 'Roles','RoleFailure') {
        $d.Template=[guid]::new(100,0,0,[byte[]]::new(8)).ToString()
        $d.Direct=[guid]::new(101,0,0,[byte[]]::new(8)).ToString()
        $d.AdminRolesLoaded=$Shape -ne 'RoleFailure'
        $d.AdminRolesComplete=$false
        Add-Group roleMembers @(1,2) Partial
        Add-Policy IncludeRole @()
        $d.Policies[0].conditions.users.includeRoles=@($d.Template)
        Add-Policy ExcludeRole @() -Risk -All
        $d.Policies[1].conditions.users.excludeRoles=@($d.Template)
        Add-Policy Independent credit
        Add-Policy Guest @()
        $d.Policies[3].conditions.users.includeUsers=@('GuestsOrExternalUsers')
        Add-Policy Direct @()
        $d.Policies[4].conditions.users.includeUsers=@($d.Direct)
        Add-Policy Disabled @() -All
        $d.Policies[5].state='disabled'
        Add-Policy Report @() -All
        $d.Policies[6].state='enabledForReportingButNotEnforced'
    } elseif ($Shape -match '^Routes(Fail|Hidden)(In|Out)$') {
        # The same failed group on both trees. The hidden twin returns an
        # apparently successful empty page to the older collector.
        if ($Shape -like 'RoutesHidden*') {
            $d.Consent=$false
            Add-Group unread @(2,4,7) OK HiddenMembership
        } else { Add-Group unread @(2,4,7) Fail }
        Add-Group covered @(1..10)
        Add-Group riskSeat @(7)
        Add-Group independent @(3)
        if ($Shape.EndsWith('Out')) {
            Add-Policy Unread covered unread
            Add-Policy RiskSeat riskSeat unread -Risk
        } else {
            Add-Policy Unread unread
            Add-Policy RiskSeat unread -Risk
        }
        Add-Policy Independent independent
    } elseif ($Shape -eq 'Unverified') {
        $d.Consent=$false
        Add-Group hidden @(1,2) OK HiddenMembership
        Add-Policy HiddenIn hidden
        Add-Policy HiddenOut @() hidden -All
    } elseif ($Shape -in 'Inclusion','Exclusion','LargeOut','LargeIn','ContinuedIn','ContinuedOut') {
        Add-Group unread @(1,2,4,5,7,8,9) Fail
        Add-Group riskSeat @(7)
        Add-Group large @(1,2,4,5,7,8,9) Large
        Add-Group later @(1,2,4,5,7,8,9) Continued
        switch ($Shape) {
            Inclusion { Add-Policy Unread unread }
            Exclusion {
                Add-Policy Unread @() unread -All
                Add-Policy RiskSeat riskSeat unread -Risk
            }
            LargeOut {
                Add-Policy Large @() large -All
                Add-Policy RiskSeat riskSeat large -Risk
            }
            LargeIn { Add-Policy Large large }
            ContinuedIn { Add-Policy Later later }
            ContinuedOut {
                Add-Policy Later @() later -All
                Add-Policy RiskSeat riskSeat later -Risk
            }
        }
    } elseif ($Shape -eq 'DefenderTarget') {
        $d.Groups.target.Mode='Continued'
    } elseif ($Shape -eq 'DefenderException') {
        $d.Groups.exception.Mode='Continued'
    } elseif ($Shape -eq 'Paging') {
        Add-Group large @(1,3) Large
        Add-Group continued @(2) Continued
        Add-Policy LargeIn large
        Add-Policy LargeOut @() large -All
        Add-Policy Continued continued
    } elseif ($Shape -notin 'Unavailable','Claims') { throw 'Unknown directory shape' }
    if ($Readable) {
        # Change only the response mode. Members, labels, policies and seat stacks
        # stay identical, including shared mailboxes at positions four and eight.
        $changed=0
        foreach ($group in $d.Groups.Values) {
            if ($group.Mode -in 'Large','Continued') { $group.Mode='OK'; $changed++ }
        }
        if (!$changed) { throw 'No readable twin for this schedule' }
    }
    $d
}

function Assert-B1Fixture($Directory) {
    foreach ($name in 'AdminRolesLoaded','AdminRolesComplete','Consent') {
        if ($Directory[$name] -isnot [bool]) { throw "Missing $name" }
    }
    foreach ($g in $Directory.Groups.Values) {
        if (!$g.ContainsKey('Visibility')) { throw 'Missing visibility' }
    }
}


# Simulate SDK discovery without importing it or contacting an endpoint.
function Get-B1Endpoint($First,$Next,$Context,$Environment) {
    $start=[uri]::new($First,[UriKind]::RelativeOrAbsolute)
    if (!$start.IsAbsoluteUri) {
        $name=(& $Context).Environment
        if (!$name) { throw 'Missing environment' }
        $cloud=& $Environment $name
        if (!$cloud.GraphEndpoint -or $cloud.Name -ne $name) { throw 'Missing endpoint' }
        $start=[uri]::new([uri]$cloud.GraphEndpoint,$First)
    }
    $link=[uri]::new($start,$Next)
    if ($start.Scheme -ne 'https' -or $link.Scheme -ne 'https' -or $link.UserInfo -or
        $start.Authority -ne $link.Authority) { throw 'Unexpected origin' }
    $link.AbsoluteUri
}
