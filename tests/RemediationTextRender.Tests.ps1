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
        $functions = foreach ($name in @('asArray','isTenantPkg','escHtml','fmtEur','riskChip','packageDisplay','packageInstructions','pkgKeyOf','userKeyOf','rowKey','renderPackageModal','renderUserModal','cleanBody','extractAmount','styleNotes','getTagLabelStyle','formatRecBody','formatRec','pbiRoleLabel','pbiActivitySection')) {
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
const el = {classList:{add(){}}}, document = {getElementById(){return el;}};
let _modalPkg, _modalIsComp, _modalUsers, _rsModalActive, DEMO_applied = false;
function updateModalProgress(){} function updateSelectAllState(){}
function crossTileHint(){return "";} function progIsDone(){return false;}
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
assert.equal(packageDisplay({...p,Display:{...d,Actions:'not an array'}}),null);
renderUserModal(u);
assert.match(el.innerHTML,/SummarySecret &lt;\/script&gt;/);
assert.match(el.innerHTML,/GroupSecret &lt;example&gt;/);
assert.match(el.innerHTML,/<details>/);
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
