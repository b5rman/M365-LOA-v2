# Reporting only. Never feed an illustration back into an engine or into a pool amount.
# Helpers and RemediationEngine are loaded by the caller so all readers see the same catalogue.
$script:FileRetryAttempts = 5
$script:FileRetryDelayMilliseconds = 100

function Invoke-LoaFileRetry {
    # Tries a file operation again, a few times, while Windows refuses it because another process holds the file for a moment.
    # A missing file or folder is permanent and is not tried again; neither is any other kind of error.
    # Same rules as Invoke-WithFileRetry in tools/Update-SkuFriendlyNames.ps1, a standalone tool that loads no modules.
    param([Parameter(Mandatory)][scriptblock]$Operation,[Parameter(ValueFromRemainingArguments)][object[]]$ArgumentList=@())
    for ($attempt = 1; ; $attempt++) {
        try {
            & $Operation @ArgumentList
            return
        } catch [IO.FileNotFoundException],[IO.DirectoryNotFoundException] {
            throw
        } catch [IO.IOException],[UnauthorizedAccessException] {
            if ($attempt -ge $script:FileRetryAttempts) { throw }
            Start-Sleep -Milliseconds $script:FileRetryDelayMilliseconds
        }
    }
}

function ConvertTo-LoaReportMoney {
    param($Value)
    if ($null -eq $Value -or "$Value".Trim() -eq '') { return $null }
    if ($Value -isnot [string]) { return ConvertTo-StableDecimal $Value }
    $s = $Value -replace '[€\s]',''
    if ($s -notmatch '^-?(?:\d+(?:[.,]\d+)?|\d{1,3}(?:,\d{3})+\.\d+|\d{1,3}(?:\.\d{3})+,\d+)$') { throw 'Invalid financial value in report input.' }
    if ($s.LastIndexOf(',') -gt $s.LastIndexOf('.')) { $s = $s.Replace('.','').Replace(',','.') }
    else { $s = $s.Replace(',','') }
    [decimal]::Parse($s,[cultureinfo]::InvariantCulture)
}

function Format-LoaReportEuro($Amount) {
    '€' + ([decimal]$Amount).ToString('N0',[cultureinfo]::InvariantCulture)
}

function Get-LoaBillingEvidence {
    param($Inventory,[hashtable]$Included,[string]$Mode)
    $known = @{}
    foreach ($r in $Inventory) {
        $key = "$($r.SkuPartNumber)".Trim()
        if (!$key) { continue }
        if ($known.ContainsKey($key)) { throw 'Duplicate license product in inventory.' }
        $known[$key] = $true
        if ((Test-SkuIsTenantLevel -Sku $key -SubscribedSkus @($r)) -or (Test-SkuIsPerServerLicense -Sku $key)) { continue }
        if ("$($r.Available)" -notmatch '^\d+$' -or [int]$r.Available -le 0) { continue }
        $seats = Get-LoaPaidPool -InventoryRow $r
        $name = Format-LoaLicenseList $key $r.'Friendly Name'
        $count = [int]$seats.Available
        $price = if ("$($r.'Monthly Unit Price (EUR)')" -notin 'N/A','Unknown','—','--') { ConvertTo-LoaReportMoney $r.'Monthly Unit Price (EUR)' }
        $booked = $Included[$key]
        $actual = if ($null -ne $booked) { $seats.PaidAvailable } else { 0 }
        if ($null -ne $booked -and "$($booked.Dept)" -match '^(\d+)\b') { $actual = [int]$Matches[1] }
        if ($actual -gt $count) { throw 'Counted capacity exceeds physical capacity.' }
        $notice = ''
        $reason = 'Paid subscription'
        $kind = 'Paid'
        $valid = "$($r.Total)" -match '^\d+$' -and "$($r.ConsumedUnits)" -match '^\d+$' -and
            ([int]$r.Total - [int]$r.ConsumedUnits) -eq $count
        $status = [string]$r.'Subscription Status'
        $trial = [string]$r.'Is Trial'
        $unknown = $seats.Split -eq 'Unverified'
        if (!$valid -or ($unknown -and ($r.'Seat Split' -eq 'Verified' -or "$($r.'Paid Seats')$($r.'Trial Seats')" -ne ''))) {
            $reason = 'Inconsistent subscription quantities'
        } elseif ($r.CapabilityStatus -ne 'Enabled' -or ($status -and $status -notin 'Enabled','Active','Warning')) {
            $reason = 'Subscription unavailable for reduction'
        } elseif ($unknown -and $trial -eq 'True') {
            $reason = 'Trial recorded'
        } elseif (!$unknown -and $seats.NotCounted -gt 0) {
            $reason = if ($seats.PaidAvailable) { 'Only the verified paid quantity is included' } else { 'No spare paid seats established' }
        } elseif ($null -eq $price -or $r.'Pricing Known' -eq 'False') {
            $reason = 'Reference price unavailable'
        } elseif ($price -le 0) {
            $reason = 'No positive reference price'
        } elseif ($unknown) {
            $reason = if (!$status) { 'Subscription status unavailable' } else { 'Paid and trial quantities unverified' }
            if ($null -eq $booked) {
                $kind = 'Unverified'
                $notice = "$name · $count unassigned. $reason. Please confirm billing before renewal. These seats are excluded from estimated savings."
            }
        }
        if ($Mode -eq 'Reproduce' -and $null -ne $booked -and ($unknown -or $actual -gt $seats.PaidAvailable)) {
            $kind = 'Historical'
            if ($unknown -and $reason -in 'Reference price unavailable','No positive reference price') {
                $reason+='. Paid and trial quantities unverified'
            }
            $notice = "$name · $count unassigned. The original assessment included $(Format-LoaReportEuro $booked.SavingsEUR) a year. $reason in the archived inventory."
        } elseif ($kind -eq 'Paid' -and $reason -ne 'Paid subscription') { $kind = 'Information' }
        [pscustomobject]@{License=$name; Available=$count; Included=$actual; Evidence=$reason
            Kind=$kind; Notice=$notice; Product=$key}
    }
    foreach ($key in $Included.Keys) {
        if (!$known.ContainsKey($key)) { throw 'Plan product not found in the paired inventory.' }
    }
}

# Capture the audit independently of any renderer or optional wording source.
# The historical dashboard could also show active Copilot users without amounts.
function Get-LoaReportAccountIndex {
    param($Rows)
    $accounts=@{}
    $visible=@{}
    foreach ($r in $Rows) {
        $id="$($r.'User Principal Name')".Trim()
        if (!$id -or $accounts.ContainsKey($id)) { throw 'A report account has no unique identifier.' }
        $saving=ConvertTo-LoaReportMoney $r.'Estimated Annual Savings (EUR)'
        if ($null -eq $saving) { throw 'Missing account savings.' }
        $cost=ConvertTo-LoaReportMoney $r.'Estimated Compliance Cost (EUR)'
        $category=[string]$r.'Assessment Category'
        $active=$category -eq 'Copilot Active' -and !$saving -and !$cost
        $accounts[$id]=@{Category=$category;Tags=([string]$r.'All Tags' -replace '\s*;\s*',';')
            Savings=$saving;Compliance=$cost;HistoricalCopilot=$active}
        if ($category -notin '','No Findings','Unlicensed' -and !$active) { $visible[$id]=$true }
    }
    @{Accounts=$accounts; DisplayIds=$visible}
}

function Get-LoaVerifiedHeatmapIndex {
    param($Profiles,[hashtable]$Index,[switch]$OriginalArchive)
    $seen=@{}
    foreach ($u in $Profiles) {
        $id="$($u.UPN)".Trim()
        $account=$Index.Accounts[$id]
        if (!$id -or !$account -or $seen.ContainsKey($id) -or
            (!$Index.DisplayIds.ContainsKey($id) -and !($OriginalArchive -and $account.HistoricalCopilot))) {
            throw 'The heatmap contains a blank, duplicate or unexpected account.'
        }
        if ($u.Category -ne $account.Category -or (@($u.RawTags) -join ';') -ne $account.Tags -or
            (ConvertTo-LoaReportMoney $u.Savings) -ne $account.Savings -or
            (ConvertTo-LoaReportMoney $u.CompCost) -ne [decimal]$account.Compliance) {
            throw 'The heatmap does not match the accounts, findings or amounts for this run.'
        }
        $seen[$id]=$u
    }
    foreach ($id in $Index.DisplayIds.Keys) {
        if (!$seen.ContainsKey($id)) { throw 'The heatmap is missing an expected account.' }
    }
    $seen
}

function Assert-LoaWorkbookPopulation {
    param($Sheet,[hashtable]$Accounts)
    $columns=@{}
    for ($i=1; $i -le $Sheet.Dimension.End.Column; $i++) { $columns[$Sheet.Cells[1,$i].Text]=$i }
    $upn=$columns['User Principal Name']
    $saving=$columns['Potential Annual Savings (€)']
    $cost=$columns['Potential Annual Compliance Cost (€)']
    $category=$columns['Assessment Category']
    $tags=$columns['All Tags']
    if (!$upn -or !$saving -or !$category -or !$tags -or $Sheet.Dimension.End.Row-1 -ne $Accounts.Count) {
        throw 'Workbook account columns or population do not match this audit.'
    }
    $seen=@{}
    for ($i=2; $i -le $Sheet.Dimension.End.Row; $i++) {
        $id=$Sheet.Cells[$i,$upn].Text.Trim()
        $account=$Accounts[$id]
        if (!$id -or !$account -or $seen.ContainsKey($id)) {
            throw "Workbook row $i has a blank, duplicate or unexpected account."
        }
        $seen[$id]=$true
        $compliance=if ($cost) { ConvertTo-LoaReportMoney $Sheet.Cells[$i,$cost].Value }
        if ((ConvertTo-LoaReportMoney $Sheet.Cells[$i,$saving].Value) -ne $account.Savings -or
            ($null -ne $account.Compliance -and $compliance -ne $account.Compliance) -or
            ($null -eq $account.Compliance -and $compliance) -or
            $Sheet.Cells[$i,$category].Text -ne $account.Category -or
            ($Sheet.Cells[$i,$tags].Text -replace '\s*;\s*',';') -ne $account.Tags) {
            throw "Workbook row $i has different findings or amounts from the account export."
        }
    }
}

function Get-LoaReportPackage {
    param($Plan)
    # Member enumeration over several empty phases returns a scalar null.
    # Enumerate each collection directly so an empty plan has zero packages.
    foreach ($phase in $Plan.Phases) {
        foreach ($package in $phase.Packages) {
            if ($null -eq $package) { throw 'Empty remediation package.' }
            $package
        }
    }
    foreach ($package in $Plan.ComplianceLane) {
        if ($null -eq $package) { throw 'Empty compliance package.' }
        $package
    }
}

function Get-LoaPlanSignature {
    param($Plan)
    $list = foreach ($p in (Get-LoaReportPackage $Plan)) {
        $members = @(foreach ($member in $p.Users) {
            [ordered]@{
                Id="$($member.UPN)".Trim().ToLowerInvariant()
                Savings=(ConvertTo-LoaReportMoney $member.SavingsEUR).ToString('G29',[cultureinfo]::InvariantCulture)
                Tags=([string]$member.AllTags -replace '\s*;\s*',';')
            }
        })
        $members = @($members | Sort-Object -Culture en-US -Property { $_.Id })
        [ordered]@{Phase=$p.Phase; Tags=@($p.Tags | Sort-Object); Count=$p.UserCount; Members=$members
            Savings=(ConvertTo-LoaReportMoney $p.SavingsEUR).ToString('G29',[cultureinfo]::InvariantCulture); Compliance=(ConvertTo-LoaReportMoney $p.ComplianceCostEUR).ToString('G29',[cultureinfo]::InvariantCulture); Hours=(ConvertTo-LoaReportMoney $p.EffortHours).ToString('G29',[cultureinfo]::InvariantCulture)}
    }
    $json = ConvertTo-Json -InputObject @($list) -Depth 6 -Compress
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json)))
}

function Get-LoaRightSizingNote($TargetLicense,[hashtable]$Actions) {
    # Match the three display axes of rsIsTargetMove. An account overlap
    # does not change the engine's Committed or Additional amounts.
    $recovery=0
    $onboarding=0
    $intuneGap=$false
    foreach ($u in $TargetLicense.Users) {
        if ($u.Population -ne 'Assessed' -or !$u.UPN -or
            ($u.CurrentBaseSku -ceq $u.TargetBaseSku -and $u.CurrentTier -ceq $u.TargetTier -and $u.CurrentTeams -ceq $u.TargetTeams)) { continue }
        if ($u.Evidence -like '*Intune app protection could not be confirmed because policy assignments or group membership were incomplete.') {
            $intuneGap=$true
        }
        $tags=$Actions[$u.UPN] -split '\s*;\s*'
        if ($tags -contains 'ONBOARDING_WATCH') { $onboarding++ }
        if ($tags -match '^(NEVER_SIGNED_IN|DORMANT|DORMANT_ADMIN|DISABLED_ACCOUNT)$') { $recovery++ }
    }
    $lines=@(
        if ($intuneGap) {
            'Intune app protection could not be confirmed for some accounts. The additional opportunities for those accounts need review.'
        }
        if ($onboarding) {
            $subject=if ($onboarding -eq 1) {'1 account is'} else {"$onboarding accounts are"}
            "$subject still in the onboarding period. Future workload needs will determine whether a smaller license fits."
        }
        if ($recovery) {
            $subject=if ($recovery -eq 1) {'1 account'} else {"$recovery accounts"}
            "For $subject, a downgrade is an alternative to license recovery if access is still needed. The two estimates cannot be combined."
        }
    )
    $lines -join ' '
}

function Add-LoaReviewNotices($Public,$Counts) {
    foreach ($scope in 'Assessment','Actions') {
        $n=$Counts[$scope].Confirmed
        $open=$Counts[$scope].Open
        if ($n -isnot [int] -or $open -isnot [int] -or $n -lt 0 -or $open -lt 0) { throw 'Invalid review counts.' }
        if (!$n) { continue }
        $area=if ($scope -eq 'Assessment') { 'across the assessment' } else { 'for accounts in the action plan' }
        $facts=if ($n -eq 1) { '1 fact' } else { "$n facts" }
        $tail=if ($open -eq 1) { '1 review check remains open' }
            elseif ($open) { "$open review checks remain open" }
            else { 'the original estimates and other conditions still apply' }
        $Public[$scope+'Review']="The consultant confirmed $facts $area, and $tail."
    }
}

# R6 supplies the validated pair during private staging. Ordinary Reproduce
# uses the original presentation, including its legacy compatibility path.
function New-LoaReproductionView($Rows,$Plan,$Run,$Resolved) {
    $counts=$null
    if ($null -ne $Run -or $null -ne $Resolved) {
        if (!$Run -or !$Resolved) { throw 'Incomplete review binding.' }
        $view=New-LoaReviewedDisplay -Run $Run -Resolved $Resolved -Rows $Rows -Plan $Plan
        $Rows=$view.Rows
        $Plan=$view.Plan
        $counts=$view.Counts
    }
    $byId=@{}
    foreach ($r in $Rows) { $byId.Add($r.'User Principal Name',$r) }
    $Plan.ComplianceLane=@(foreach ($p in $Plan.ComplianceLane) { ConvertTo-LoaCompliancePackage $p })
    foreach ($p in (Get-LoaReportPackage $Plan)) {
        foreach ($u in $p.Users) {
            if ($p.Tags -contains 'UNASSIGNED_POOL' -or $p.Tags -contains 'TEAMS_ROOMS_BASIC') {
                $u.Name=Format-LoaLicenseList $u.UPN $u.Name
                continue
            }
            $r=$byId[$u.UPN]
            if (!$r -or (ConvertTo-LoaReportMoney $u.SavingsEUR) -ne (ConvertTo-LoaReportMoney $r.'Estimated Annual Savings (EUR)')) {
                throw 'Archived package member does not match this account export.'
            }
            if ($u -is [Collections.IDictionary]) {
                $u['AssessmentSummary']=$r.'Assessment Summary'
                $u['AssessmentDetails']=$r.'Assessment Details'
                $u['Category']=$r.'Assessment Category'
                $u['Licenses']=Format-LoaLicenseList $r.'Assigned Licenses' $r.'License Friendly Names'
                continue
            }
            $u | Add-Member NoteProperty AssessmentSummary $r.'Assessment Summary' -Force
            $u | Add-Member NoteProperty AssessmentDetails $r.'Assessment Details' -Force
            $u | Add-Member NoteProperty Category $r.'Assessment Category' -Force
            $u | Add-Member NoteProperty Licenses (Format-LoaLicenseList $r.'Assigned Licenses' $r.'License Friendly Names') -Force
        }
    }
    @{Rows=$Rows;Plan=$Plan;Counts=$counts}
}

function New-LoaReportSnapshot {
    [CmdletBinding()]
    param([ValidateSet('Live','Reproduce','Reassess')]$Mode='Live',[string]$Stamp,[string]$Period,
        $Rows,$Inventory,$Summary,$Plan,[hashtable]$SourceHashes=@{},[hashtable]$ReviewCounts)
    $Plan = Get-LoaOrderedReportPlan $Plan
    $index = Get-LoaReportAccountIndex $Rows
    $indexed = $index.Accounts
    [decimal]$assigned = 0
    [decimal]$cost = 0
    $measured = $true
    foreach ($account in $indexed.Values) {
        $assigned += $account.Savings
        if ($null -eq $account.Compliance) { $measured=$false } else { $cost += $account.Compliance }
    }
    $overview = @{}
    [decimal]$oldPool=0
    $poolCheck=$null
    foreach ($r in $Summary) {
        if ($r.Tier -eq 'Overview') {
            if ($overview.ContainsKey($r.Category)) { throw 'Duplicate overview measure.' }
            $overview[$r.Category]=$r
        } elseif ($r.Tier -eq 'Pool') {
            $value = ConvertTo-LoaReportMoney $r.'Annual Amount (EUR)'
            if ($r.Category -match '^POOL WASTE TOTAL') { $poolCheck=$value } else { $oldPool+=$value }
        }
    }
    if ($null -ne $poolCheck -and $poolCheck -ne $oldPool) { throw 'Pool rows disagree with the original subtotal.' }
    $spend=ConvertTo-LoaReportMoney $overview['Total Annual M365 Spend'].'Annual Amount (EUR)'
    $potential=ConvertTo-LoaReportMoney $overview['Estimated Optimization Potential'].'Annual Amount (EUR)'
    if ($null -eq $spend -or $null -eq $potential -or [int]$overview['Total Annual M365 Spend'].Users -ne $indexed.Count) {
        throw 'Missing or mismatched executive summary for this run.'
    }
    $originalCost=ConvertTo-LoaReportMoney $overview['Estimated Annual Compliance Cost'].'Annual Amount (EUR)'
    if ($measured -and $null -ne $originalCost -and $originalCost -ne $cost) { throw 'Compliance amount disagrees with the account export.' }
    $included=@{}
    $people=@{}
    [decimal]$pool=0
    [decimal]$planned=0
    [decimal]$coverage=0
    [decimal]$hours=0
    $phases=@()
    foreach ($phase in $Plan.Phases) {
        [decimal]$phaseSum=0
        foreach ($p in $phase.Packages) {
            $phaseSum+=ConvertTo-LoaReportMoney $p.SavingsEUR
            $hours+=ConvertTo-LoaReportMoney $p.EffortHours
            if ($p.Tags -contains 'UNASSIGNED_POOL') {
                foreach ($member in $p.Users) {
                    if ($included.ContainsKey($member.UPN)) { throw 'Duplicated unassigned product.' }
                    $included[$member.UPN]=$member
                    $pool+=ConvertTo-LoaReportMoney $member.SavingsEUR
                }
                if ($pool -ne (ConvertTo-LoaReportMoney $p.SavingsEUR)) { throw 'Pool package does not reconcile.' }
            }
        }
        $planned+=$phaseSum
        $phases+=$phaseSum
    }
    foreach ($p in $Plan.ComplianceLane) { $coverage+=ConvertTo-LoaReportMoney $p.ComplianceCostEUR }
    $packages=@(Get-LoaReportPackage $Plan)
    foreach ($p in $packages) {
        if ($p.Tags -contains 'UNASSIGNED_POOL' -or $p.Tags -contains 'TEAMS_ROOMS_BASIC') { continue }
        if ($p.UserCount -ne @($p.Users).Count) { throw 'Package member count does not reconcile.' }
        $seen=@{}
        foreach ($u in $p.Users) {
            if (!$indexed.ContainsKey($u.UPN) -or $seen.ContainsKey($u.UPN)) { throw 'Unmatched or duplicate account in a remediation package.' }
            $account=$indexed[$u.UPN]
            if ((ConvertTo-LoaReportMoney $u.SavingsEUR) -ne $account.Savings -or
                ([string]$u.AllTags -replace '\s*;\s*',';') -ne $account.Tags) {
                throw 'Remediation member findings or savings disagree with the account export.'
            }
            # Only actual package membership counts. A secondary finding on
            # the account may have been held out of the action plan.
            $people[$u.UPN]=(@($people[$u.UPN]) + @($p.Tags)) -join ';'
            $seen[$u.UPN]=$true
        }
    }
    $totals=$Plan.Totals
    if ($people.Count -ne $totals.UserCount -or $planned -ne (ConvertTo-LoaReportMoney $totals.SavingsEUR) -or
        $coverage -ne (ConvertTo-LoaReportMoney $totals.ComplianceCostEUR) -or $hours -ne (ConvertTo-LoaReportMoney $totals.EffortHours)) {
        throw 'Remediation membership, amounts or effort do not reconcile.'
    }
    [decimal]$unplanned=0
    [decimal]$extraCost=0
    foreach ($u in $Plan.Unplanned) { $unplanned+=ConvertTo-LoaReportMoney $u.SavingsEUR; $extraCost+=ConvertTo-LoaReportMoney $u.ComplianceCostEUR }
    # Rebase only the pool term, using the existing plan result. No repricing or
    # recreation of the account or tenant right-sizing engines.
    if ($Mode -eq 'Reassess') {
        $spend += $pool - $oldPool
        $potential += $pool - $oldPool
    } elseif ($oldPool -ne $pool) { throw 'The summary and remediation pool disagree.' }
    if ($planned+$unplanned -ne $potential -or ($measured -and $coverage+$extraCost -ne $cost)) { throw 'Audit figures disagree with planned and unplanned amounts.' }
    $pct=if ($spend -gt 0) { [math]::Round($potential/$spend*100,1) } else { 0 }
    $inventoryView=@(Get-LoaBillingEvidence $Inventory $included $Mode)
    $notes=@($inventoryView | Where-Object Notice | Sort-Object -Stable -Culture en-US -CaseSensitive License,Product | Select-Object License,Available,Included,Evidence,Kind,Notice)
    $date=[datetime]::ParseExact($Stamp,'yyyyMMdd_HHmmss',[cultureinfo]::InvariantCulture)
    $label='Assessment · '+$date.ToString('dd MMM yyyy',[cultureinfo]::InvariantCulture)+' · '+$Period
    $today=(Get-Date).ToString('dd MMM yyyy',[cultureinfo]::InvariantCulture)
    if ($Mode -eq 'Reproduce') { $label+=" · Regenerated $today · Original results preserved" }
    if ($Mode -eq 'Reassess') { $label+=" · Reassessed $today · Current remediation and subscription rules applied to archived evidence" }
    $public=[ordered]@{Label=$label; Notes=$notes; Heading='Unassigned licenses · Billing review'}
    if ($ReviewCounts) {
        if ($Mode -ne 'Reproduce') { throw 'Review notices require Reproduce.' }
        Add-LoaReviewNotices $public $ReviewCounts
    }
    $public.RightSizingNote=Get-LoaRightSizingNote $Plan.TargetLicense $people
    $trialProducts=Get-LoaTrialProductMap $Inventory
    if ($trialProducts.Count) {
        # A trial can affect annual license value without contributing to
        # savings. Only describe estimates backed by the account evidence.
        $public.HasTrialValue=$true
        $kinds=@{}
        foreach ($row in $Rows) {
            $kind=Get-LoaTrialEstimateKind $row $trialProducts
            if ($kind) { $kinds[$kind]=$true }
        }
        $messages=@(
            if ($kinds.Trial) {
                'Estimates for trial licenses use list prices. They represent future costs that could be avoided if those licenses would otherwise be purchased.'
            }
            if ($kinds.Mixed) {
                'For estimates involving subscriptions with both paid and trial seats, the audit cannot identify which seats are billed. Savings on those subscriptions may be lower.'
            }
        )
        if ($messages.Count) {
            $public.TrialNotice=$messages -join ' '
        }
    }
    $facts=[ordered]@{Version=1;Mode=$Mode;Run=$Stamp;Period=$Period;Accounts=$indexed.Count;ActionAccounts=$people.Count
        Packages=$packages.Count;Effort=$hours;Assigned=$assigned;Pool=$pool;PoolProducts=$included.Count
        Spend=$spend;Potential=$potential;Percent=$pct;Compliance=$(if ($measured) {$cost})
        Planned=$planned;Unplanned=$unplanned;PlannedCompliance=$coverage;UnplannedCompliance=$extraCost;Phases=$phases}
    @{Facts=$facts;Public=$public;Accounts=$indexed;DisplayIds=$index.DisplayIds;Inventory=$inventoryView;Plan=$Plan;OriginalPool=$oldPool;Original=$overview
      Signature=(Get-LoaPlanSignature $Plan);SourceHashes=$SourceHashes;Tiles=@();PoolRows=@()}
}

function Get-LoaReportNotice {
    param($View)
    $encode = { param($v) [Net.WebUtility]::HtmlEncode([string]$v) }
    $lines = @("<div class='loa-report-note' style='font-size:12px;line-height:1.55;margin:10px 0;color:inherit;overflow-wrap:anywhere'>")
    $lines += "<div style='opacity:.85'>$(& $encode $View.Label)</div>"
    if ($View.TrialNotice) { $lines += "<div style='font-weight:600;margin-top:4px'>$(& $encode $View.TrialNotice)</div>" }
    if ($View.Notes.Count) {
        $lines += "<details style='margin-top:8px;padding:10px 14px;border:1px solid rgba(231,174,79,.44);border-radius:8px;background:rgba(231,174,79,.07)'><summary style='cursor:pointer;font-weight:600;color:#f5c377'>$(& $encode $View.Heading)</summary>"
        foreach ($note in $View.Notes) {
            $lines += "<p style='margin:10px 0 2px'>$(& $encode $note.Notice)</p>"
        }
        $lines += '</details>'
    }
    ($lines + '</div>') -join "`n"
}

function Add-LoaReportWorkbookView {
    param($Book,$Snapshot,[switch]$Detailed)
    $info=$Snapshot.Public
    $sheets=$Book.Workbook.Worksheets
    $sheet=if ($Detailed) { $sheets['Executive Summary'] } else { $sheets['Assessments'] }
    if (!$sheet) { $sheet=$sheets['Assessments'] }
    if ($sheet) {
        $n=$sheet.Dimension.End.Row+2
        $c=$sheet.Cells[$n,1,$n,3]
        $c.Merge=$true
        $c.Style.WrapText=$true
        $sheet.Row($n).Height=38
        $sheet.Cells[$n,1].Value=$info.Label
        $sheet.Cells[$n,1].Style.Font.Bold=$true
        if ($Detailed -and $info.TrialNotice) {
            $n++
            $sheet.Cells[$n,1,$n,3].Merge=$true
            $sheet.Cells[$n,1].Value=$info.TrialNotice
            $sheet.Cells[$n,1].Style.WrapText=$true
            $sheet.Cells[$n,1].Style.Font.Bold=$true
            $sheet.Row($n).Height=72
        }
        if ($info.Notes.Count) {
            $n++
            $sheet.Cells[$n,1].Value=$info.Heading
            $sheet.Cells[$n,1].Style.Font.Bold=$true
            $sheet.Cells[$n,1].Style.Font.Color.SetColor([Drawing.Color]::FromArgb(144,83,0))
            $sheet.Cells[$n,2,$n,3].Merge=$true
            $sheet.Cells[$n,2,$n,3].Style.WrapText=$true
            $sheet.Row($n).Height=38
            $sheet.Cells[$n,2].Value=if ($info.Notes.Kind -notcontains 'Historical') {
                'Excluded from estimated savings'
            } elseif ($info.Notes.Kind -contains 'Unverified') {
                'See Subscription Evidence for included and excluded seats.'
            } else { 'Already in original estimate' }
        }
    }
    $ws=if ($Detailed) { $sheets['SKU Inventory'] } else { $sheets['License Inventory'] }
    if ($ws) {
        $lookup=@{}
        foreach ($item in $Snapshot.Inventory) {
            if ($lookup.ContainsKey($item.License)) { $lookup[$item.License]=$null } else { $lookup[$item.License]=$item }
        }
        $col=$ws.Dimension.End.Column+1
        foreach ($h in @('Included seats','Billing evidence')) {
            $ws.Cells[1,$col].Value=$h
            $ws.Cells[1,$col].Style.Font.Bold=$true
            $ws.Column($col).Width=if ($h -eq 'Billing evidence') {50} else {22}
            $col++
        }
        for ($i=2; $i -le $ws.Dimension.End.Row; $i++) {
            $item=$lookup[$ws.Cells[$i,1].Text]
            if (!$item) { continue }
            $ws.Cells[$i,($col-2)].Value=$item.Included
            $ws.Cells[$i,($col-1)].Value=$item.Evidence
        }
    }
    if (!$info.Notes.Count) {return}
    $tab=$sheets.Add('Subscription Evidence')
    $headers='License','Unassigned','Included seats','Billing evidence','Assessment and follow-up','In estimated savings'
    $widths=40,16,19,34,65,24
    for ($i=1; $i -le $headers.Count; $i++) {
        $tab.Cells[1,$i].Value=$headers[$i-1]
        $tab.Column($i).Width=$widths[$i-1]
    }
    $i=1
    foreach ($item in $info.Notes) {
        $i++
        $tab.Cells[$i,1].Value=$item.License
        $tab.Cells[$i,2].Value=$item.Available
        $tab.Cells[$i,3].Value=$item.Included
        $tab.Cells[$i,4].Value=$item.Evidence
        $tab.Cells[$i,5].Value=if ($item.Kind -eq 'Historical') {
            'The original estimate included these seats. Please confirm billing before renewal.'
        } else { 'Please confirm billing before deciding whether to reduce the subscription.' }
        $tab.Cells[$i,6].Value=if ($item.Kind -eq 'Historical') { 'Yes, original result' } else { 'No' }
        $tab.Row($i).Height=42
    }
    $region=$tab.Cells[1,1,$i,6]
    $region.Style.WrapText=$true
    $region.Style.VerticalAlignment='Center'
    $tab.Tables.Add($region,'SubscriptionEvidence').TableStyle='Medium6'
    $tab.View.FreezePanes(2,2)
}

function Read-LoaEmbeddedData {
    param([string]$Html,[ValidateSet('USERS','REMPLAN','TILES','POOL_SKUS')][string]$Key)
    # Strict data extraction only. Never invoke JavaScript or expressions from archived files.
    $m=[regex]::Matches($Html, "(?m)^\s*const $Key\s*=\s*([^\r\n]+?);\s*$")
    if ($m.Count -ne 1) {throw "Missing or ambiguous $Key data."}
    $m[0].Groups[1].Value | ConvertFrom-Json -DateKind String -Depth 60 -ErrorAction Stop
}

function Get-LoaWordBodyText([string]$Path) {
    $z=[IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $reader=[IO.StreamReader]::new($z.GetEntry('word/document.xml').Open())
        try {
            $xml=[xml]::new()
            $xml.XmlResolver=$null
            $xml.LoadXml($reader.ReadToEnd())
            ($xml.SelectNodes("//*[local-name()='p']") | ForEach-Object { $_.InnerText }) -join "`n"
        } finally { $reader.Dispose() }
    } finally { $z.Dispose() }
}

function Assert-LoaReportSet {
    [CmdletBinding()]
    param(
        [hashtable]$Snapshot,[string]$Folder,[switch]$NoHeatmap,[switch]$Secure,
        [string[]]$FailedReports=@(),
        [Collections.Generic.List[string]]$StandardErrors
    )
    $f=$Snapshot.Facts
    $stamp=$f.Run
    $files=@{}
    foreach ($type in 'RemediationPlan','OptimizationHeatmap','LicenseAssessment','RemediationProposal','AssessmentReport') {
        # A renderer can leave a partial file even after throwing. Never promote it.
        if ($type -in $FailedReports) { continue }
        if ($NoHeatmap -and $type -eq 'OptimizationHeatmap') { continue }
        $ext=if ($type -in 'RemediationPlan','OptimizationHeatmap') {'html'} elseif ($type -eq 'LicenseAssessment') {'xlsx'} else {'docx'}
        if ($Secure -and $ext -eq 'docx') {continue}
        $mask=if ($type -in 'LicenseAssessment','AssessmentReport') { "M365_$($type)_*.$ext" } else { "M365_$($type)_$stamp.$ext" }
        $matchesOnDisk=@(Get-ChildItem -LiteralPath $Folder -Filter $mask -File)
        if ($null -ne $StandardErrors -and ($matchesOnDisk.Count -eq 0 -or
                ($matchesOnDisk.Count -eq 1 -and !$matchesOnDisk[0].Length))) {
            $message="No completed $type deliverable."
            if ($ext -eq 'docx') { $StandardErrors.Add($message) }
            Write-Warning $message
            continue
        }
        if ($matchesOnDisk.Count -ne 1 -or !$matchesOnDisk[0].Length) { throw "Missing or ambiguous $type deliverable." }
        $files[$type]=$matchesOnDisk[0].FullName
    }
    # Check every available report against the snapshot, even when its companion
    # failed. A reconciliation failure blocks publication of the entire batch.
    $readback=$Snapshot.Plan
    if ($files.RemediationPlan) {
        $text=Get-Content -LiteralPath $files.RemediationPlan -Raw
        $readback=Read-LoaEmbeddedData $text REMPLAN
        if ((Get-LoaPlanSignature $readback) -ne $Snapshot.Signature -or $readback.Totals.UserCount -ne $f.ActionAccounts -or
            (ConvertTo-LoaReportMoney $readback.Totals.SavingsEUR) -ne $f.Planned -or
            (ConvertTo-LoaReportMoney $readback.Totals.ComplianceCostEUR) -ne $f.PlannedCompliance -or
            !$text.Contains($Snapshot.Html)) { throw 'Remediation HTML failed membership or financial reconciliation.' }
    }
    if ($files.OptimizationHeatmap) {
        $heat=Get-Content -LiteralPath $files.OptimizationHeatmap -Raw
        $visible=[Net.WebUtility]::HtmlDecode($heat)
        foreach ($value in $f.Spend,$f.Potential) {
            if (!$visible.Contains("$(Format-LoaReportEuro $value)/yr")) { throw 'A dashboard financial headline differs.' }
        }
        if (!$heat.Contains($Snapshot.Html)) { throw 'The dashboard reporting basis differs.' }
        [decimal]$rendered=0
        foreach ($t in (Read-LoaEmbeddedData $heat TILES)) {
            if (!$t.countOnly) {
                $rendered+=ConvertTo-LoaReportMoney $t.savingsExact
                $rendered+=ConvertTo-LoaReportMoney $t.complianceSavings
            }
        }
        if ($rendered -ne $f.Potential) { throw 'Dashboard categories do not reconcile with the report snapshot.' }
        $profiles=Get-LoaVerifiedHeatmapIndex (Read-LoaEmbeddedData $heat USERS) $Snapshot
        foreach ($p in (Get-LoaReportPackage $readback)) {
            if ($p.Tags -contains 'UNASSIGNED_POOL' -or $p.Tags -contains 'TEAMS_ROOMS_BASIC') { continue }
            foreach ($u in $p.Users) {
                $id="$($u.UPN)".Trim()
                if (!$Snapshot.DisplayIds.ContainsKey($id)) { continue }
                $record=$profiles[$id]
                if (!$record -or $record.AssessmentSummary -cne $u.AssessmentSummary -or $record.AssessmentDetails -cne $u.AssessmentDetails) {
                    throw 'The two dashboards do not contain the same assessment.'
                }
            }
        }
    }
    if ($files.LicenseAssessment) {
        $excel=Open-ExcelPackage -Path $files.LicenseAssessment
        try {
            $accounts=$excel.Workbook.Worksheets['User Report']
            $summary=$excel.Workbook.Worksheets['Assessments']
            if (!$accounts -or ($accounts.Dimension.End.Row-1) -ne $f.Accounts -or !$summary) { throw 'Workbook population or assessment summary mismatch.' }
            Assert-LoaWorkbookPopulation $accounts $Snapshot.Accounts
            $view=@{}
            for ($i=2; $i -le $summary.Dimension.End.Row; $i++) { $view[$summary.Cells[$i,1].Text]=$summary.Cells[$i,3].Value }
            $headline=if ($Snapshot.Public.TrialNotice) { 'Annual Optimization Potential' } else { 'Potential Annual Savings' }
            if (!$view.ContainsKey($Snapshot.Public.Label) -or !$view.ContainsKey($headline) -or
                ($Snapshot.Public.TrialNotice -and !$view.ContainsKey($Snapshot.Public.TrialNotice)) -or
                ((ConvertTo-LoaReportMoney $view[$headline]) -ne $f.Potential) -or
                ($null -ne $f.Compliance -and (ConvertTo-LoaReportMoney $view['Potential Compliance Costs']) -ne $f.Compliance)) {
                throw 'Workbook totals disagree with this report set.'
            }
            if ($Snapshot.Public.Notes.Count) {
                $extra=$excel.Workbook.Worksheets['Subscription Evidence']
                if (!$extra -or $extra.Dimension.End.Row -ne $Snapshot.Public.Notes.Count+1) { throw 'Subscription evidence is incomplete.' }
                $i=1
                foreach ($note in $Snapshot.Public.Notes) {
                    $i++
                    if ($extra.Cells[$i,1].Text -ne $note.License -or $extra.Cells[$i,2].Value -ne $note.Available -or
                        $extra.Cells[$i,3].Value -ne $note.Included -or $extra.Cells[$i,4].Text -ne $note.Evidence) {
                        throw 'Subscription evidence differs from this report set.'
                    }
                }
            }
        } finally { $excel.Dispose() }
    }
    if (!$Secure) {
        foreach ($type in 'AssessmentReport','RemediationProposal') {
            if (!$files[$type]) { continue }
            $body=Get-LoaWordBodyText $files[$type]
            $expected=if ($type -eq 'AssessmentReport') { @($f.Spend,$f.Potential) } else { @($f.Planned)+@($f.Phases | Where-Object { $_ -gt 0 }) }
            if ($f.Compliance -and $type -eq 'AssessmentReport') { $expected+=$f.Compliance }
            if ($f.PlannedCompliance -and $type -eq 'RemediationProposal') { $expected+=$f.PlannedCompliance }
            foreach ($amount in $expected) {
                $expectedText='€'+([decimal]$amount).ToString('N0',[cultureinfo]'de-DE')
                if ($amount -and !$body.Contains($expectedText)) { throw "$type is missing the expected amount $expectedText." }
            }
            $notice=if ($type -eq 'AssessmentReport') { $Snapshot.Public.AssessmentReview } else { $Snapshot.Public.ActionsReview }
            if ($notice -and !$body.Contains($notice)) { throw "$type is missing the review notice." }
            if (!$body.Contains($Snapshot.Public.Label)) { throw "$type is missing the report basis." }
            if ($Snapshot.Public.TrialNotice -and !$body.Contains($Snapshot.Public.TrialNotice)) { throw "$type is missing the trial disclosure." }
            foreach ($item in $Snapshot.Public.Notes) {
                # Historical inclusions use grouped whole euros, localized for Word only.
                $notice=$item.Notice -replace '(?<=€\d{1,3}(?:,\d{3})*),(?=\d{3}\b)','.'
                if (!$body.Contains($notice)) { throw "$type is missing a subscription disclosure." }
            }
        }
    }
    $files
}

function New-LoaLiveSnapshot {
    param($Root,$Stamp,$Period,$Csv,$InventoryPath,$Summary,$Catalogue,[bool]$Reviewed)
    $accountRows=@(Import-Csv -LiteralPath $Csv)
    $inventory=if ($InventoryPath) { @(Import-Csv -LiteralPath $InventoryPath) }
    $config=Get-EngagementConfig -ScriptRoot $Root
    $actions=Import-RemediationActions -Path (Join-Path $Root 'remediation/RemediationActions.json')
    $p=Build-RemediationPlan -UserRows $accountRows -SkuRows @($inventory) -ActionData $actions -Config $config -SkuData $Catalogue -IncludePresentation:$Reviewed
    if ($Reviewed) { $p=ConvertTo-LoaRemediationDisplayPlan -Plan $p }
    Set-LoaDeadlineLabels $p (Get-LoaReportAuditDate -ReportCsv $Csv)
    $snapshot=New-LoaReportSnapshot Live $Stamp $Period $accountRows $inventory $Summary $p
    $snapshot.Html=Get-LoaReportNotice $snapshot.Public
    $snapshot
}
