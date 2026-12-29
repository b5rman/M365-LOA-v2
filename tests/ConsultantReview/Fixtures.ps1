# R0 uses #507's external service doubles and its original guest seat.
. "$PSScriptRoot/../CaConsultantFixtures.ps1"
. "$PSScriptRoot/AdvisoryExpectation.ps1"
$reviewBase='d81e2e7aac9ada8109942f1ba4516063c3b93e58'

function Initialize-ReviewTree([string]$Destination,[switch]$Frozen,[string]$Reference) {
    $root=[IO.Path]::GetFullPath("$PSScriptRoot/../..")
    $paths='Invoke-M365LOA.ps1','Invoke-LOAReportRegeneration.ps1','modules','scenarios','data','remediation','postprocess','report','packaging/loa-runtime-contract.json'
    $null=New-Item -ItemType Directory -Path $Destination -ErrorAction Stop
    if ($Reference) {
        if ($Frozen -or $Reference -cnotmatch '^[0-9a-f]{40}$') { throw 'Invalid independent reference' }
        $reviewBase=$Reference
    }
    if ($Frozen -or $Reference) {
        git -C $root archive --format=zip -o "$Destination.zip" $reviewBase -- @paths
        if ($LASTEXITCODE) { throw 'Frozen commit unavailable' }
        [IO.Compression.ZipFile]::ExtractToDirectory("$Destination.zip",$Destination)
    } else {
        $items=git -C $root ls-files --cached --others --exclude-standard -- @paths
        if ($LASTEXITCODE) { throw 'Candidate inventory unavailable' }
        foreach ($name in $items) {
            $target=Join-Path $Destination $name
            $null=[IO.Directory]::CreateDirectory((Split-Path $target))
            [IO.File]::Copy("$root/$name",$target)
        }
    }
    $stubs=Get-CaStubMap
    # Keep real Excel, Power BI classification and profile conversion.
    $stubs.Remove('ExcelWriter')
    $stubs.Remove('PbiActivityCollection')
    foreach ($key in $stubs.Keys) { Set-Content "$Destination/modules/$key.psm1" $stubs[$key] }
    # stub only the desktop Office automation. Never install packages in the harness.
    if (!(Test-Path "$Destination/modules/Connection.psm1")) { throw 'No offline boundary' }
    @'
function Complete-LoaWordDocument { param($Path) $global:refreshCount++; @{Finalized=$false;Reason='Offline'} }
function Install-LoaDocxPackage { param($RepositoryRoot) @{Available=$true} }
'@ | Set-Content "$Destination/modules/DocxFinalize.psm1"
}

function New-ReviewFixture {
    $d=Get-CaFixture Granted
    $d.Clock=[datetime]::new(2026,12,23,12,0,0,[DateTimeKind]::Utc)
    $d.Inventory.UserLicenseMap[$d.Users[2]]='POWER_BI_PRO; MCOEV'
    # Keep the active E3 account outside 080 so 245 can ask about Plan 2.
    # Keep the original web user as well, so TargetLicense has a measured base.
    $src=$d.Users[6]
    $extra=$src.Replace('position7','position8')
    $d.Users+=@($extra)
    $d.Inventory.AllUPNs=$d.Users
    $person=$d.Inventory.LkpUserObj[$src].PSObject.Copy()
    $person.Id=[guid]::new(8,0,0,[byte[]]::new(8)).ToString()
    $person.DisplayName='Position 8'
    $d.Inventory.IdToUpn[$person.Id]=$extra
    $d.Inventory.LkpUserObj[$extra]=$person
    $d.Inventory.UserLicenseMap[$extra]='ENTERPRISEPACK'
    $d.Inventory.UserDisabledPlansMap[$extra]=@()
    $d.Inventory.LkpSignIn[$extra]=$d.Inventory.LkpSignIn[$src].Clone()
    $d.Inventory.LkpMailboxPrimarySmtp[$extra]=$extra
    $d.Inventory.LkpSmtpToUpn[$extra]=$extra
    foreach ($name in 'Email','Teams','Mailbox','ActiveUser') {
        $d.Lookups[$name][$extra]=$d.Lookups[$name][$src].PSObject.Copy()
    }
    $d.Lookups.ActiveUser[$extra].'User Principal Name'=$extra
    $d.Inventory.SubscribedSkus=@(foreach ($item in @(@('POWER_BI_PRO',5),@('ENTERPRISEPACK',3),@('MCOEV',1))) {
        [pscustomobject]@{SkuPartNumber=$item[0];ConsumedUnits=$item[1];AppliesTo='User';CapabilityStatus='Enabled'
            PrepaidUnits=@{Enabled=$item[1];Warning=0;Suspended=0}}
    })
    $d
}

function Invoke-ReviewCapture([string]$Workspace,[switch]$Frozen,[string]$Selector='Standard',[switch]$OptIn,[switch]$Projection,[switch]$Eligible,[switch]$Exclusions,[switch]$LateRender,[string]$Fault,[string]$NoticeCase,[string]$Reference,[string]$Individual,[switch]$DisplayPrediction) {
    $tree=Join-Path $Workspace 'product'
    if ($DisplayPrediction -and !$Frozen -and !$Reference) { throw 'A display prediction needs an independent reference' }
    Initialize-ReviewTree $tree -Frozen:$Frozen -Reference $Reference
    if ($DisplayPrediction) { Set-ReviewFixtureAdvice $tree }
    $result=Join-Path $Workspace 'evidence.json'
    $options=@('-Selector',$Selector)
    if ($Selector -ne 'Secure') {
        $node=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
        if ($LASTEXITCODE -or !(Test-Path "$node/docx/package.json")) { throw 'Install the CI docx dependency before capture' }
        $options+=@('-NodePath',$node)
    }
    $excel=(Get-Module -ListAvailable ImportExcel | Where-Object Version -eq '7.8.10' | Select-Object -First 1).Path
    if (!$excel) { throw 'Expected ImportExcel 7.8.10' }
    if ($NoticeCase) {
        if (!$OptIn -or !$Eligible) { throw 'Need the isolated pilot' }
        $options+=@('-NoticeCase',$NoticeCase)
    }
    if ($Individual) {
        if ($NoticeCase -cnotin 'Neither','Held') {throw 'Expected isolated disclosure control'}
        $options+=@('-Individual',$Individual)
    }
    if ($OptIn) { $options+='-OptIn' }
    if ($Eligible) { $options+='-Eligible' }
    if ($Exclusions) { $options+='-Exclusions' }
    if ($LateRender) { $options+='-LateRender' }
    if ($Projection) { $options+='-Projection' }
    if ($Fault) { $options+=@('-Fault',$Fault) }
    $trace=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/Capture.ps1" -Tree $tree -Result $result -Excel $excel @options 2>&1
    if ($LASTEXITCODE -or !(Test-Path $result)) { throw "R0 capture failed: $($trace -join [Environment]::NewLine)" }
    Get-Content -LiteralPath $result -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
}

function New-ReviewStandIn {
    # Harness-only envelope, using the disabled account package from ReportSnapshot
    # and the booked guest reference from GuestCaLedger. No engine result is inferred.
    $guest=Import-Csv "$PSScriptRoot/../B1Parity/GuestCaLedger.csv" | Where-Object Name -eq FirstOut
    if ($guest.Future -ne '35712') { throw 'Guest fixture changed' }
    @{
        USERS=@(
            @{AssessmentSummary='Uncertain';AssessmentDetails='Need unknown. Calls unknown.';Confidence='Review'}
            @{AssessmentDetails='Coverage unknown.';Compliance=102;GuestCents=$guest.Future}
        )
        Target=@{Amount=0}
        Plan=@(@{SavingsEUR=152.88;Tags=@('DISABLED_ACCOUNT')})
        Word=@('Two checks remain.')
    }
}
