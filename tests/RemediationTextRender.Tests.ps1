Describe 'Reviewed remediation HTML and Word' {
    BeforeAll {
        $root = Join-Path $PSScriptRoot '..'
        $run = '20991202_010203'
        [pscustomobject]@{
            'User Principal Name'='masked@example.invalid'; 'Display Name'='MaskedIdentity'; 'All Tags'='OVERLAPPING;CA_COMPLIANCE'
            'Estimated Annual Savings (EUR)'='0'; 'Estimated Compliance Cost (EUR)'='0'
            'Assessment'='Legacy overlap | Legacy coverage'
            'Assessment Summary'='SummarySecret </script>'
            'Assessment Details'='GroupSecret <example> | PolicySecret & WorkspaceSecret'
        } | Export-Csv "$TestDrive/M365_LicenseOptimization_$run.csv"
        & "$root/postprocess/M365-RemediationPlan.ps1" -OutputFolder $TestDrive -DemoOutput -AssessmentTextMode Reviewed *> $null
        & "$root/postprocess/M365-RemediationDoc.ps1" -OutputFolder $TestDrive -PayloadOnly -AssessmentTextMode Reviewed *> $null
        $html = Get-Content "$TestDrive/M365_RemediationPlan_$run.html" -Raw
        $demo = Get-Content "$TestDrive/M365_RemediationPlan_$($run)_DEMO.html" -Raw
        $payloadPath = "$TestDrive/M365_RemediationProposal_$run.json"
        $payload = Get-Content $payloadPath -Raw
        $plan = ($payload | ConvertFrom-Json).plan
    }
    It 'uses the heatmap assessment panel, summary typography and disclosure styles' {
        $html | Should -Match '\.modal-rec\{[^}]*background:var\(--navy-surface\)[^}]*font-size:13px'
        $html | Should -Match '\.modal-rec summary\{[^}]*color:var\(--p-teal\)[^}]*font-weight:600'
        $html | Should -Match '\.modal-rec details\[open\] summary\{margin-bottom:8px\}'
        $html | Should -Match '\.assessment-summary li\{margin:0 0 5px\}'
    }
    It 'keeps the zero Teams usage prerequisite alongside approval and unknown coverage checks' {
        Import-Module "$root/modules/RemediationText.psm1" -Force
        $catalog = Get-Content "$root/remediation/RemediationActions.json" -Raw | ConvertFrom-Json
        $pkg = [pscustomobject]@{
            Tags=@('TEAMS_UNBUNDLING'); UserCount=2; VerificationQuestion=''
            Prerequisites=@($catalog.Actions.TEAMS_UNBUNDLING.Prerequisites) + 'Custom approval'
            DisplayEvidence=@{ExchangeVerified=$true;Counts=@{Total=2;Admin=1}}
        }
        $text=Get-LoaRemediationText $pkg Savings
        $text.Lead | Should -Match 'no Teams activity'
        $text.Lead | Should -Match '1 of 2 accounts'
        $text.Checks | Should -Contain 'Custom approval'
        $text.Checks | Should -Contain 'Zero Teams activity confirmed'
        $text.Checks -join ' ' | Should -Match 'agreement.*EEA'
        $text.Question | Should -Match 'upcoming work'
        $pkg.Prerequisites | Should -Contain 'Zero Teams activity confirmed'
        $pkg.Tags=@('DORMANT')
        $pkg.Prerequisites=$catalog.Actions.DORMANT.Prerequisites
        $text=Get-LoaRemediationText $pkg Savings
        $text.Checks -join ' ' | Should -Match 'Keep the license if a hold or retention marker applies'
        $text.Checks -join ' ' | Should -Not -Match 'Review-confidence'
        $pkg.DisplayEvidence.ExchangeVerified=$false
        $pkg.Prerequisites=@('Check Exchange Online manually before acting')
        $text=Get-LoaRemediationText $pkg Savings
        $text.Lead | Should -Match 'could not verify'
        $text.Checks | Should -Contain 'Check Exchange Online manually before acting'
    }
    It 'keeps narrow-screen scrolling inside the account table' {
        $html | Should -Match '\.modal-box \.modal-table\{[^}]*overflow-x:auto'
    }
    It 'uses the same aggregate projection and leaves personal text out of demo and Word payloads' {
        ($demo+$payload) | Should -Not -Match 'MaskedIdentity|GroupSecret|SummarySecret|PolicySecret|WorkspaceSecret|masked@example'
        $plan.Phases[0].Packages[0].Display.Actions[0] | Should -Match 'only if'
        $html | Should -Match 'GroupSecret'
        $html | Should -Not -Match 'SummarySecret </script>'
        $htmlPlan = ([regex]::Match($html,'const REMPLAN = (.+);').Groups[1].Value | ConvertFrom-Json)
        $htmlPlan.Phases[0].Packages[0].Display.Actions[0] | Should -BeExactly $plan.Phases[0].Packages[0].Display.Actions[0]
    }
    It 'runs the emitted JS for packages, legacy progress keys, filtered evidence and safe fallback' -Skip:(!(Get-Command node -ErrorAction SilentlyContinue)) {
        $functions = foreach ($name in @('asArray','isTenantPkg','renderKpis','pkgCard','overallCounts','renderProgressToolbar','escHtml','fmtEur','formatAssessmentSummary','formatAssessmentAmounts','formatSupportingFindings','formatAssessmentField','riskChip','packageDisplay','packageInstructions','pkgKeyOf','userKeyOf','rowKey','pkgKeys','renderPackageModal','accountOverlapNote','renderUserModal','cleanBody','extractAmount','styleNotes','getTagLabelStyle','formatRecBody','formatRec','pbiRoleLabel','pbiActivitySection')) {
            $fn = [regex]::Match($html,"(?m)^function $name\([^\r\n]*?\) \{(?:[^\r\n]*\}\r?$|[\s\S]*?^\})")
            $fn.Success | Should -BeTrue -Because $name
            $fn.Value
        }
        $js = @'
const fs = require("node:fs"), assert = require("node:assert/strict");
const source = fs.readFileSync(process.argv[2], "utf8");
const plan = JSON.parse(source.match(/const REMPLAN = (.+);/)[1]);
const p = plan.Phases[0].Packages[0], u = p.Users[0], d = p.Display;
const TAG_DISPLAY_LABELS = {}, TAG_LABEL_STYLE_MAP = {};
const REMPLAN={Totals:{UserCount:1,SavingsEUR:108010.32,ComplianceCostEUR:5122.2},
  Phases:[{Packages:[p,{Tags:['UNASSIGNED_POOL'],Users:[{UPN:'pool'}]}]}],ComplianceLane:plan.ComplianceLane};
function rsProgKeys(){return [];}
function progCount(){return 0;}
function pkgProgressHtml(){return '';}
const el = {classList:{add(){}}}, document = {getElementById(){return el;}};
let _modalPkg, _modalIsComp, _modalUsers, _rsModalActive, DEMO_applied = false;
function updateModalProgress(){} function updateSelectAllState(){}
function crossTileHint(){return "";} function progIsDone(){return false;}
renderKpis();
assert.match(el.innerHTML,/Potential Annual Savings.*€108,010\/yr/);
assert.match(el.innerHTML,/Potential Compliance Costs.*€5,122\/yr/);
assert.match(el.innerHTML,/Accounts with Actions.*class="value">1</);
assert.match(el.innerHTML,/Remediation Packages.*class="value">3</);
renderProgressToolbar();
assert.match(el.innerHTML,/Phase account rows: 1 · Compliance rows: 1 · License products: 1/);
assert.match(el.innerHTML,/0 of 3 items complete/);
assert.match(pkgCard({...p,DeadlineDate:'01/01/2000',DeadlineLabel:'Recorded deadline passed · 01 Jan 2000'},0,0),/Recorded deadline passed · 01 Jan 2000/);
assert.match(pkgCard(p,0,0),/1 account</);
const key = rowKey(p, false, u);
const legacy = {...p}; delete legacy.Display;
assert.equal(key, rowKey(legacy, false, u));
assert.notEqual(key, rowKey(p, true, u));
renderPackageModal(p, false);
const body = el.innerHTML;
let pos = -1;
for(const s of [d.Lead,...d.Checks,d.Question,...d.Actions,d.Verify]) {
  const next = body.indexOf(escHtml(s)); assert(next > pos, s); pos = next;
}
assert(packageInstructions({...d,Actions:['A; <B>']}).includes('A; &lt;B&gt;'));
const lead=packageInstructions({...d,Lead:'Access is protected. Preserve <mail>. Keep files.'});
assert.match(lead,/<p>Access is protected\.<\/p> <ul><li>Preserve &lt;mail&gt;\.<\/li> <li>Keep files\.<\/li><\/ul>/);
assert.match(lead,/After the change/);
assert.equal(packageDisplay({...p,Display:{...d,Actions:'not an array'}}),null);
renderUserModal(u);
assert.match(el.innerHTML,/SummarySecret &lt;\/script&gt;/);
assert.match(el.innerHTML,/GroupSecret &lt;example&gt;/);
assert.match(el.innerHTML,/<div class="modal-field"><div class="mf-label">Assessments<\/div><div class="modal-rec"[^>]*><div class="assessment-summary">/);
assert.match(el.innerHTML,/<details><summary>Supporting findings \(2\)<\/summary>/);
assert.equal(formatAssessmentAmounts('€1.234,50/yr'), '€1,235/yr');
renderUserModal({...u,AssessmentSummary:'Access is blocked. Keep files. Check services. The €152.88 annual estimate applies to reassignment.',
  AssessmentDetails:'Annual cost: €152,88 | PolicySecret'});
assert.match(el.innerHTML,/<p>Access is blocked\.<\/p>\s*<ul><li>Keep files\.<\/li> <li>Check services\.<\/li><\/ul>/);
assert.match(el.innerHTML,/<p class="assessment-estimate">The <strong>€153<\/strong> annual estimate/);
assert.doesNotMatch(el.innerHTML,/€152[.,]88/);
_modalIsComp = true; _modalPkg = plan.ComplianceLane[0];
renderUserModal(u);
assert.match(el.innerHTML,/PolicySecret &amp; WorkspaceSecret/);
assert.doesNotMatch(el.innerHTML,/SummarySecret|GroupSecret/);
_modalPkg={Tags:['NOT_PRESENT']};
renderUserModal(u);
assert.match(el.innerHTML,/PolicySecret/); assert.doesNotMatch(el.innerHTML,/SummarySecret/);
_modalIsComp = false;
renderUserModal({...u,AssessmentDetails:'truncated'});
assert.match(el.innerHTML,/Legacy overlap/); assert.doesNotMatch(el.innerHTML,/SummarySecret/);
renderUserModal({...u,AssessmentSummary:''});
assert.doesNotMatch(el.innerHTML,/<details>/); assert.match(el.innerHTML,/PolicySecret/);
DEMO_applied = true; renderUserModal(u);
assert.doesNotMatch(el.innerHTML,/SummarySecret|PolicySecret|GroupSecret/);
'@
        ($functions -join [Environment]::NewLine) + [Environment]::NewLine + $js | Set-Content "$TestDrive/render.cjs"
        & node "$TestDrive/render.cjs" "$TestDrive/M365_RemediationPlan_$run.html"
        $LASTEXITCODE | Should -Be 0
    }
    It 'R01-R08 preserves people-only scope apart from products and room licenses, using historical headers' {
        $stamp = '20991202_010204'
        1..19 | ForEach-Object {
            [pscustomobject]@{
                'User Principal Name'="seat$_@example.invalid"
                'All Tags'=if ($_ -le 3) {'DISABLED_ACCOUNT'} elseif ($_ -le 17) {'DORMANT'} else {'CA_COMPLIANCE'}
                'Estimated Annual Savings (EUR)'=if ($_ -le 17) {'100'} else {'0'}
                'Estimated Compliance Cost (EUR)'=if ($_ -gt 17) {'25'} else {'0'}
                'Recommendation'='Original recommendation'
            }
        } | Export-Csv "$TestDrive/M365_LicenseOptimization_$stamp.csv"
        1..7 | ForEach-Object {
            [pscustomobject]@{
                SkuPartNumber=if ($_ -lt 7) { "PRODUCT_$_" } else {'Microsoft_Teams_Rooms_Pro'}
                'Friendly Name'="Product $_"; AppliesTo='User'; Total=3; ConsumedUnits=if ($_ -lt 7) { 2 } else { 3 }
                Available=if ($_ -lt 7) { 1 } else { 0 }
                'Monthly Unit Price (EUR)'='10'; 'Subscription Status'='Enabled'; CapabilityStatus='Enabled'
                'Is Trial'='False'; 'Next Lifecycle Date'='15/02/2100'
            }
        } | Export-Csv "$TestDrive/M365_SkuInventory_$stamp.csv"
        & "$root/postprocess/M365-RemediationDoc.ps1" -ReportCsv "$TestDrive/M365_LicenseOptimization_$stamp.csv" -OutputFolder $TestDrive -PayloadOnly -AssessmentTextMode Reviewed *> $null
        $aggregate = (Get-Content "$TestDrive/M365_RemediationProposal_$stamp.json" -Raw | ConvertFrom-Json).plan
        $aggregate.Totals.UserCount | Should -Be 19
        $aggregate.Totals.ComplianceCostEUR | Should -Be 50
        $one,$two = $aggregate.Phases
        ($one.Packages | Where-Object { $_.Display.ScopeUnit -eq 'account' }).UserCount | Should -Be 3
        ($two.Packages | Where-Object { $_.Display.ScopeUnit -eq 'account' }).UserCount | Should -Be 14
        $pool = $one.Packages | Where-Object { $_.Display.ScopeUnit -eq 'license product' }
        $pool.UserCount | Should -Be 6
        $pool.DeadlineDate | Should -Be '15/02/2100'
        ($two.Packages | Where-Object { $_.Display.ScopeUnit -eq 'room license' }).UserCount | Should -Be 1
    }

    It 'R01-R08 renders scope, checks before actions and a separate zero compliance cost' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue) -or !(Test-Path "$PSScriptRoot/../node_modules/docx") -and !(Test-Path "$PSScriptRoot/../report/node_modules/docx")) {
        $file = "$TestDrive/reviewed.docx"
        & node "$root/report/remediation-doc.js" $payloadPath $file
        $LASTEXITCODE | Should -Be 0
        $zip = [IO.Compression.ZipFile]::OpenRead($file)
        try {
            $reader = [IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
            try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
        $copy = $plan.Phases[0].Packages[0].Display
        $doc = $xml.GetElementsByTagName('w:t').InnerText -join ' '
        $doc | Should -Match 'The plan covers 1 account\.'
        $doc | Should -Match 'additional annual license costs'
        $doc | Should -Match 'Scope'
        $doc | Should -Not -Match 'MaskedIdentity|GroupSecret|PolicySecret|payback|hourly'
        $last=-1
        foreach ($part in @($copy.Lead)+$copy.Checks+@($copy.Question)+$copy.Actions+@($copy.Verify)) {
            $doc.IndexOf($part) | Should -BeGreaterThan $last
            $last=$doc.IndexOf($part)
        }
    }
}
