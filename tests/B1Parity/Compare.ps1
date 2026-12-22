# Arm sources are never imported into the Pester host. The baseline always comes from Git,
# even when CI checks out a synthetic merge. Each worker uses a private, disposable copy.
. "$PSScriptRoot/Scope.ps1"

function New-B1Tree {
    param($Root,$Work,$Name,[switch]$Candidate,[switch]$Historical)
    $path = Join-Path $Work $Name
    [void](New-Item $path -ItemType Directory)
    $parts = 'modules','scenarios','data','remediation','postprocess','Invoke-M365LOA.ps1'
    if ($Candidate) {
        foreach ($part in $parts) { Copy-Item -LiteralPath (Join-Path $Root $part) -Destination $path -Recurse }
    } else {
        $pin = if ($Historical) { '69c983add1304fe98646153a6f5aaacfb078a5ff' } else { '9bab5c6ec91a20d2ef09bc38a49f522feebadd0c' }
        $revision = git -C $Root rev-parse --verify "$pin^{commit}"
        if ($LASTEXITCODE -or $revision -ne $pin) { throw 'B1 baseline unavailable. Use full history.' }
        $zip = Join-Path $Work "$Name.zip"
        git -C $Root archive --format=zip -o $zip $revision -- @parts
        if ($LASTEXITCODE) { throw 'Could not extract frozen baseline' }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$path)
    }
    $path
}

function Invoke-B1Worker {
    param($Tree,$Work,$Phase,$Shape,$Digest='',[switch]$Readable)
    $worker = Join-Path $PSScriptRoot "$Phase.ps1"
    $mode=if ($Readable) { 'Readable' } else { 'Scheduled' }
    $out = & "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File $worker $Tree $Work $Shape $Digest $mode 2>&1
    if ($LASTEXITCODE -or !(Test-Path "$Work/$Phase.json")) {
        throw "$Phase worker failed on $Shape. $(@($out | Select-Object -Last 12) -join [Environment]::NewLine)"
    }
    Get-Content -LiteralPath "$Work/$Phase.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String
}

function Invoke-B1Arm {
    param($Tree,$Work,$Shape='Core',[switch]$Readable)
    [void](New-Item $Work -ItemType Directory)
    $map = Invoke-B1Worker $Tree $Work Map $Shape -Readable:$Readable
    $digest=(Get-FileHash "$Work/Map.json").Hash
    $book = Invoke-B1Worker $Tree $Work Book $Shape $digest
    foreach ($key in $book.Keys) { $map[$key] = $book[$key] }
    $map
}

function Compare-B1Results {
    param($First,$Second,$Declared,[ValidateSet('Master','Declared')]$Phase='Master')
    # Only the frozen Git arm may supply a readable twin. The phase selects a single
    # expected result. The request contract for the corrected reader belongs to C1.
    $transport='Requests','Pages','Retries'
    $reference=$First
    if ($Phase -eq 'Declared') {
        if (!$Declared) { throw 'Missing readable master twin' }
        $reference=$Declared
    }
    $keys=@($First.psbase.Keys) + @($reference.psbase.Keys) + @($Second.psbase.Keys)
    foreach ($key in ($keys | Sort-Object -Unique)) {
        if (!$reference.Contains($key) -or !$Second.Contains($key)) { $key; continue }
        if ($Phase -eq 'Declared' -and $key -in $transport) { continue }
        if ((ConvertTo-Json -InputObject $reference[$key] -Depth 60 -Compress) -cne
            (ConvertTo-Json -InputObject $Second[$key] -Depth 60 -Compress)) { $key }
    }
}

# Each exact group read runs once, even when several policies share a
# failed result. Continuations preserve both the query and eventual header.
function Get-B1ReaderReference($Master, $Shape, $Readable, $Phase) {
    $reference = if ($Phase -eq 'Declared') { $Readable.Clone() } else { $Master.Clone() }
    $seen = @{}
    $requests = foreach ($request in $reference.Requests) {
        if ($seen[$request]) { continue }
        $seen[$request]=$true
        if ($request -match '^page:([^:]+):([12])\|') {
            $name=$Matches[1]
            $page=$Matches[2]
            $query='$select=userPrincipalName&$top=999&$count=true'
            $suffix='&$skiptoken=second'
            if ($page -eq '2') { $query += $suffix }
            "page:${name}:${page}|query=$query|headers=consistencylevel=eventual"
            if ($Shape -eq "Defender$name" -or $name -in 'later','continued') {
                "page:${name}:2|query=$query$suffix|headers=consistencylevel=eventual"
            }
        } else { $request }
    }
    $reference.Requests = @($requests)
    $reference.Pages = @($requests | Where-Object { $_ -like 'page:*' }).Count
    $reference.Retries = 0
    return $reference
}

function Invoke-B1Comparison {
    param($Root,$Work)
    $baseTree = New-B1Tree $Root $Work 'master'
    $candidateTree = New-B1Tree $Root $Work 'candidate' -Candidate
    $base = Invoke-B1Arm $baseTree "$Work/first"
    $repeat = Invoke-B1Arm $baseTree "$Work/repeat"
    $candidate = Invoke-B1Arm $candidateTree "$Work/current"
    @{ Base=$base; Repeat=$repeat; Candidate=$candidate; BaselineTree=$baseTree; CandidateTree=$candidateTree
       Differences=@(Compare-B1ScopeResults (Get-B1ReaderReference $base Core) $candidate Core); Drift=@(Compare-B1Results $base $repeat) }
}

# Recover JSON's round-trip decimal spelling before testing exact cents.
function ConvertTo-B1Money([Parameter(Mandatory)]$Value) {
    $culture=[cultureinfo]::InvariantCulture
    $amount=if ($Value -is [double]) {
        [decimal]::Parse($Value.ToString('R',$culture),[Globalization.NumberStyles]::Float,$culture)
    } else { [decimal]$Value }
    if ($amount -ne [math]::Round($amount,2)) { throw 'Not an exact cent amount' }
    $amount
}

function Assert-B1Sensitivity($Baseline,$Altered) {
    if ($Baseline.Stamps[0].CaPolicies -cne 'Credit' -or $Altered.Stamps[0].CaPolicies -cne '') {
        throw 'Missing stage 1 credit mismatch'
    }
    foreach ($arm in $Baseline,$Altered) {
        $row=$arm.Rows[0]
        if (255 -notin $row.Producer -or 190 -in $row.Producer -or 85 -in $row.Producer -or
            $row.Breakdown -notmatch '^E3_TO_E1=[0-9.]+$') { throw 'Wrong price witness' }
    }
    if (((ConvertTo-B1Money $Altered.Rows[0].Savings) - (ConvertTo-B1Money $Baseline.Rows[0].Savings)) -ne 76.92d) {
        throw 'Missing stage 2 booking mismatch'
    }
}
