# Exercise both workbook passes and the actual account modal on synthetic rows.
BeforeAll {
    $stamp = '20990101_000000'
    $folder = $TestDrive
    function New-DisplayRow([string]$Name, [string]$Tags, [string]$Summary, [string]$Details) {
        [pscustomobject]@{
            'User Principal Name' = "$Name@example.invalid"
            'Display Name' = $Name
            Department = 'Example'
            Assessment = (('Original evidence.' , 'Original condition.', 'Original telemetry.')[0..(($Tags.Split(';')).Length - 1)] -join ' | ')
            'Assessment Category' = 'Dormant'
            'Assessment Confidence' = 'Review'
            'All Tags' = $Tags
            'Assessment Tier' = '1'
            'Annual License Cost (EUR)' = 123
            'Estimated Annual Savings (EUR)' = 40
            'Estimated Compliance Cost (EUR)' = 0
            'License Friendly Names' = 'Microsoft 365 E3'
            'Assigned Licenses' = 'SPE_E3'
            'Admin Privilege Level' = ''
            'Copilot Active Apps' = ''
            'Has Exchange License' = 'True'
            'Has Teams License' = 'True'
            'Has OneDrive License' = 'True'
            'Has SharePoint License' = 'True'
            'Exchange Intensity' = 'Low'
            'Teams Intensity' = 'Low'
            'OneDrive Intensity' = 'Low'
            'SharePoint Intensity' = 'Low'
            'No Desktop Apps' = 'True'
            'Uses Desktop Apps' = 'False'
            'Savings Breakdown' = 'DORMANT=40'
            'Power Apps Launches' = 3
            'Mailbox Hold Evidence' = 'Check preservation.'
            'Assessment Summary' = $Summary
            'Assessment Details' = $Details
        }
    }
    $warning = "Check preservation first.`n`nReview policy O'Neil & `"Ω`" </script><img src=x>."
    $rows = @(
        New-DisplayRow 'held' 'DORMANT; DORMANT; COPILOT_ACTIVE' $warning 'Review access first. | A possible change could save €90 a year. | Secondary telemetry.'
        New-DisplayRow 'partial' 'DORMANT; DORMANT' 'Inconsistent summary.' 'Truncated detail.'
        New-DisplayRow 'expanded' 'DORMANT' '' 'Evidence without summary.'
        New-DisplayRow 'single' 'DORMANT' 'Only once.' 'Only once.'
        New-DisplayRow 'formula' 'DORMANT' '=1+2' '=2+2'
        New-DisplayRow 'empty' 'DORMANT; DORMANT' 'Inconsistent summary.' 'Truncated detail. |  '
        New-DisplayRow 'missing' 'DORMANT' 'Inconsistent summary.' ''
        New-DisplayRow 'untagged' '' 'The available data revealed no license issues for this account.' ''
    )
    $rows[-1].'Assessment Category' = 'No Findings'
    $rows[-1].'Assessment Tier' = ''
    $rows[-1].'Estimated Annual Savings (EUR)' = 0
}

Describe 'Reviewed account in the emitted heatmap' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue)) {
    BeforeAll {
        $rows | Export-Csv -LiteralPath "$folder/M365_LicenseOptimization_$stamp.csv"
        & "$PSScriptRoot/../postprocess/M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $page = Get-Content "$folder/M365_OptimizationHeatmap_*.html" -Raw
        $js = ([regex]::Matches($page, '(?s)<script>(.*?)</script>') | Where-Object { $_.Value -match 'const USERS\s*=' }).Groups[1].Value
        # As in HeatmapHtml.Tests.ps1, supply only browser primitives. Run the entire script,
        # including its own event registration, click handler and modal renderer.
        $stub = @'
const boxes = {};
const any = new Proxy(function(){}, {get:(t,p)=>p===Symbol.toPrimitive ? ()=>'' : any, apply:()=>any, set:()=>true});
function box(id) {
  return boxes[id] ||= {id, innerHTML:'', dataset:{}, style:{}, classList:any, value:'',
    addEventListener(type,fn){this[type]=fn}, setAttribute(){}, getAttribute(){return null}, removeAttribute(){},
    querySelector:()=>any, querySelectorAll:()=>[], appendChild(){}, insertAdjacentHTML(){}};
}
var document = {getElementById:box,querySelector:()=>any,querySelectorAll:()=>[],addEventListener(){},
  createElement:()=>box(Math.random()),documentElement:any,body:box('body')};
var window = {innerWidth:390,innerHeight:800,matchMedia:()=>({matches:false}),addEventListener(){},location:{search:''}};
var localStorage = {getItem:()=>'1',setItem(){}};
'@
        $probe = @'
const result = {};
const sample = {...USERS[0], Savings:152.88, RawTags:['DORMANT'],
  AssessmentSummary:'Sign-in is blocked. Retain 2.75 GB. Preserve <mail> & files. The €152.88 annual estimate applies to license reassignment.',
  AssessmentDetails:'Storage is 2.75 GB. Annual cost: €152,88'};
showUserDetail(sample);
result.rounded = box('modal-content').innerHTML;
result.prices = formatAssessmentAmounts('€12.74/mo (€152.88/yr), €1,234.50, €1.234,50, €8.70 a month.');
result.rawSummary = sample.AssessmentSummary;
TILES.push({label:'Test split (Tier 1)',base:'Test split',tier:1,users:1,savings:153,desc:'Example'},
           {label:'Test split (Tier 2)',base:'Test split',tier:2,users:1,savings:12,desc:'Example'});
renderDashboard();
result.labels = box('dash-tiles').innerHTML + box('dash-breakdown').innerHTML;
for (const u of USERS) {
  showUserDetail(u);
  result[u.Name] = box('modal-content').innerHTML;
}
const mb = box('modal-box');
mb.dataset.backTile = '0';
let returned = false;
mb.click({target:{closest:s=>s.includes('details') || s.includes('summary')},stopPropagation(){returned=true}});
result.returned = returned;
result.raw = USERS.find(u=>u.Name==='held').Rec;
window.location.search = '?demo=1';
showUserDetail(USERS.find(u=>u.Name==='held'));
result.demo = box('modal-content').innerHTML;
require('fs').writeFileSync(process.argv[2], JSON.stringify(result));
'@
        Set-Content "$folder/render.cjs" ($stub, $js, $probe -join "`n") -Encoding utf8
        $run = & node "$folder/render.cjs" "$folder/result.json" 2>&1
        if ($LASTEXITCODE) { throw "Modal failed in Node: $run" }
        $modal = Get-Content "$folder/result.json" -Raw | ConvertFrom-Json
    }
    It 'uses the display name to break equal savings ranks in both account views' {
        $accounts=($page -split '(?m)^const USERS\s*=\s*',2)[1].Split([char]10)[0].Trim().TrimEnd(';') | ConvertFrom-Json
        $accounts.Count | Should -BeGreaterThan 1
        $ordered=@($accounts | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='Savings';Descending=$true},Name,UPN)
        ($accounts.UPN -join ',') | Should -BeExactly ($ordered.UPN -join ',')
        $cap=($page -split '(?m)^const CAP_USERS\s*=\s*',2)[1].Split([char]10)[0].Trim().TrimEnd(';') | ConvertFrom-Json
        ($cap.upn -join ',') | Should -BeExactly ($ordered.UPN -join ',')
    }
    It 'shows whole annual euros in the modal and separates the opening, evidence and estimate safely' {
        $modal.rounded | Should -Match 'Est\. Potential Savings/yr</div>\s*<div [^>]+>€153</div>'
        $modal.rounded | Should -Match '<p>Sign-in is blocked\.</p>\s*<ul><li>Retain 2\.75 GB\.</li> <li>Preserve &lt;mail&gt; &amp; files\.</li></ul>'
        $modal.rounded | Should -Match '<p class="assessment-estimate">The <strong>€153</strong> annual estimate applies to license reassignment\.'
        $modal.rounded | Should -Not -Match '€152[.,]88'
        $modal.rawSummary | Should -Match '€152\.88'
        $modal.prices | Should -Be '€12.74/mo (€153/yr), €1,235, €1,235, €8.70 a month.'
    }
    It 'keeps both split tiles and both category bars without tier suffixes' {
        ([regex]::Matches($modal.labels,'>Test split</div>')).Count | Should -Be 4
        $modal.labels | Should -Not -Match '\(Tier [12]\)'
    }
    It 'keeps the warning before disclosure and maps visible cards without a comparison badge' {
        $modal.held | Should -Match '(?s)<p>Check preservation first\.</p>.*<p>Review policy O&#39;Neil &amp; &quot;Ω&quot; &lt;/script&gt;&lt;img src=x&gt;\.</p>.*<details[^>]*><summary[^>]*>Supporting findings \(2\)</summary>.*Review access first\..*€90'
        $modal.held | Should -Not -Match 'Secondary telemetry|Original evidence|rgba\(255,159,128,\.15\)|<img src=x>'
        $modal.raw | Should -Be $rows[0].Assessment
        $modal.returned | Should -BeFalse
    }
    It 'renders valid details immediately when a summary is absent or identical' {
        $modal.expanded | Should -Match 'Evidence without summary'
        $modal.expanded | Should -Not -Match '<details'
        [regex]::Matches($modal.single,'Only once\.').Count | Should -Be 1
    }
    It 'keeps all original evidence expanded if a segment is missing or empty' {
        foreach ($html in $modal.partial, $modal.empty) {
            $html | Should -Match '(?s)Original evidence.*Original condition'
            $html | Should -Not -Match 'Inconsistent|Truncated|<details'
        }
        $modal.missing | Should -Match 'Original evidence'
        $modal.missing | Should -Not -Match 'Inconsistent|<details'
    }
    It 'suppresses both reviewed fields in the client demo view' {
        $modal.demo | Should -Not -Match 'Check preservation first|Review access first'
    }
    It 'omits reviewed free text from the static demo utility output' -Skip:(-not (Get-Command python -ErrorAction SilentlyContinue) -or -not (Test-Path "$PSScriptRoot/../anonymize_heatmap.py")) {
        $page.Contains('Check preservation first.') | Should -BeTrue
        Set-Content "$folder/demo-input.html" ("const DEMO_CHARACTER_NAMES = ['Example'];`n" + $page)
        & python "$PSScriptRoot/../anonymize_heatmap.py" "$folder/demo-input.html" "$folder/demo.html" *> $null
        $LASTEXITCODE | Should -Be 0
        $demo = Get-Content "$folder/demo.html" -Raw
        $demo.Contains('Check preservation first.') | Should -BeFalse
        $demo.Contains('Review access first.') | Should -BeFalse
    }
}

Describe 'Reviewed Excel display' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/ExcelWriter.psm1" -Force
        $overview = [pscustomobject]@{ Tier='Overview'; Category='Total Annual Spend'; Users=8; 'Annual Amount (EUR)'=984; 'Pct of Spend'='' }
        $veryLong=((1..60 | ForEach-Object { "Condition $_ applies to the retained services." }) -join ' ')+' Final archive condition.'
        $rows[3].'Assessment Summary'=$veryLong
        $original = Export-LicenseOptimizationXlsx -UserRows $rows -SummaryRows @($overview) -OutputFolder $folder -Timestamp $stamp 6>$null
        & "$PSScriptRoot/../postprocess/M365-SummaryXLS.ps1" -OutputFolder $folder -SourceXlsx $original *> $null
    }
    It 'keeps one compact row per account with safe, complete evidence in <book> / <sheet>' -ForEach @(
        @{book='Optimization';sheet='User Report'}, @{book='Optimization';sheet='Dormant'}
        @{book='Assessment';sheet='User Report'}, @{book='Assessment';sheet='Dormant'}
    ) {
        $path = (Get-ChildItem -LiteralPath $folder -Filter "M365_License${book}_*.xlsx").FullName
        $pkg = Open-ExcelPackage -Path $path
        try {
            $ws = $pkg.Workbook.Worksheets[$sheet]
            $cols = @{}
            foreach ($c in 1..$ws.Dimension.End.Column) { $cols[$ws.Cells[1,$c].Text] = $c }
            $cols.ContainsKey('Assessment') | Should -Be ($book -eq 'Assessment')
            $cols.ContainsKey('Savings Breakdown') | Should -BeFalse
            $cols.ContainsKey('License Friendly Names') | Should -BeFalse
            $ws.Cells[2,$cols['Assigned Licenses']].Text | Should -BeExactly 'Microsoft 365 E3'
            $rows[0].'Assigned Licenses' | Should -BeExactly 'SPE_E3'
            $cols.ContainsKey('Power Apps Launches') | Should -Be ($book -eq 'Optimization')
            $ws.Cells[2,$cols['Mailbox Hold Evidence']].Value | Should -Be 'Check preservation.'
            $ws.Cells[2,$cols['Assessment Category']].Text | Should -Be 'Dormant'
            if ($book -eq 'Assessment') {
                $cols['Assessment'] | Should -Be 4
                $cols['Supporting Findings'] | Should -Be 5
                $ws.Column($cols['All Tags']).Hidden | Should -BeTrue
                $ws.Column($cols['Assessment Tier']).Hidden | Should -BeTrue
            } else {
                $cols['Assessment Summary'] | Should -Be 4
                $cols['Assessment Details'] | Should -Be 5
            }
            $cols['Assessment Category'] | Should -Be 6
            function Read-AccountNarrative($RowIndex, $ColumnIndex) {
                $cell=$ws.Cells[$RowIndex,$ColumnIndex]
                if (!$cell.Hyperlink) { return $cell.Value }
                $target=$cell.Hyperlink.ReferenceAddress
                $target | Should -Match "^'Full Findings'!A\d+$"
                $first=[int]($target -replace '^.*!A','')
                $full=$pkg.Workbook.Worksheets['Full Findings']
                $account=$ws.Cells[$RowIndex,1].Text
                $kind=$ws.Cells[1,$ColumnIndex].Text
                $full.Cells[$first,1].Text | Should -BeExactly $account
                $full.Cells[$first,2].Text | Should -BeExactly $kind
                $content=for ($i=$first; $i -le $full.Dimension.End.Row; $i++) {
                    if ($full.Cells[$i,1].Text -ne $account -or $full.Cells[$i,2].Text -ne $kind) { break }
                    $full.Cells[$i,3].Text
                }
                $content -join [Environment]::NewLine
            }
            if ($book -eq 'Assessment') {
                $ws.Cells[2,4].Hyperlink | Should -Not -BeNullOrEmpty
                $ws.Cells[2,4].Value | Should -Match '(?s)Check preservation first.*Review policy'
                $veryLong.Length | Should -BeGreaterThan 2100
                $ws.Cells[5,4].Value -replace '\s+•?\s*', ' ' | Should -BeExactly $veryLong
                $ws.Cells[5,4].Hyperlink | Should -Not -BeNullOrEmpty
                $ws.Cells[5,4].Hyperlink.Display | Should -BeNullOrEmpty -Because 'desktop Excel rejects a long duplicate of the cell text in the link'
                $ws.Row(5).Height | Should -Be 18
                $ws.Column(4).Width | Should -BeLessOrEqual 48
                $ws.Cells[5,4].Comment.Text -replace '\s+•?\s*', ' ' | Should -BeExactly $veryLong
                (Read-AccountNarrative 5 4) -replace '\s+•?\s*', ' ' | Should -BeExactly $veryLong
                $ws.Cells[2,5].Hyperlink | Should -Not -BeNullOrEmpty
                (Read-AccountNarrative 2 4) -replace '\r?\n+', ' ' | Should -BeExactly ($warning -replace '\r?\n+', ' ')
            } else {
                $ws.Cells[2,4].Value | Should -BeExactly $warning
            }
            (Read-AccountNarrative 2 5) | Should -Match '(?s)Review access first\.\r?\n.*€90'
            $ws.Cells[3,4].Text | Should -BeNullOrEmpty
            (Read-AccountNarrative 3 5) | Should -Match '(?s)Original evidence.*Original condition'
            $ws.Cells[4,5].Text | Should -Be 'Evidence without summary.'
            $ws.Cells[8,4].Text | Should -BeNullOrEmpty
            $ws.Cells[8,5].Text | Should -Be 'Original evidence.'
            if ($sheet -eq 'User Report') {
                (Read-AccountNarrative 9 4) | Should -Be 'The available data revealed no license issues for this account.'
                $ws.Cells[9,5].Text | Should -BeNullOrEmpty
            }
            foreach ($r in 2..$ws.Dimension.End.Row) { $ws.Row($r).Height | Should -Be 18 }
            $ws.Column($cols['Assigned Licenses']).Width | Should -BeLessOrEqual 48
            foreach ($col in 4,5) {
                $ws.Column($col).Hidden | Should -BeFalse
                $ws.Cells[2,$col].Style.WrapText | Should -BeFalse
                $ws.Cells[6,$col].Formula | Should -BeNullOrEmpty
                $ws.Cells[6,$col].Value | Should -Match '=\d\+2'
            }
            $rows[0].Assessment | Should -Match 'Original evidence'
        } finally { $pkg.Dispose() }
    }
}
