# DocxFinalize.Tests.ps1 -- Complete-LoaWordDocument (modules/DocxFinalize.psm1): after node
# writes a Word deliverable, Word itself refreshes and re-saves it so nothing in the file says
# "generated": the Table of Contents is filled (no update-fields prompt on first open), the
# application and author properties are Word's own, and the media parts carry Word's names.
#
# Word automation can hang (a leftover instance, a first-run dialog), so the refresh runs in
# a background job with a watchdog and the wrappers treat every failure as "skipped": the
# document node wrote is still the deliverable, and Word fills the contents on first open.
# The Word path itself runs only when LOA_TEST_WORD=1 (it needs Word and an interactive
# desktop); everything else here runs everywhere.
#
# The module also holds Install-LoaDocxPackage, the one install of the pinned docx npm package
# that both Word wrappers call before they start node. Its Describes are at the end of the file:
# the helper itself (npm answered by a function in the module's scope, a temp folder as the
# repository root), the pin (exact, and equal to packaging/loa-runtime-contract.json), and the
# source pins that keep an install block out of the two wrappers.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\DocxFinalize.psm1" -Force -DisableNameChecking
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $script:work = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-docxfinalize-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:work -Force | Out-Null

    # A minimal but valid .docx: one paragraph, a Table of Contents field flagged dirty, and
    # the update-fields setting -- the shape docx-js hands over.
    function script:New-MinimalDocx {
        param([string]$Path)
        $ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/></Types>'
        $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'
        $docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/></Relationships>'
        $doc = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:fldChar w:fldCharType="begin" w:dirty="true"/><w:instrText xml:space="preserve">TOC \o "1-3" \h</w:instrText><w:fldChar w:fldCharType="separate"/><w:fldChar w:fldCharType="end"/></w:r></w:p><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Fixture heading</w:t></w:r></w:p><w:sectPr/></w:body></w:document>'
        $settings = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:updateFields/></w:settings>'
        $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($pair in @(@('[Content_Types].xml', $ct), @('_rels/.rels', $rels), @('word/_rels/document.xml.rels', $docRels), @('word/document.xml', $doc), @('word/settings.xml', $settings))) {
                $entry = $zip.CreateEntry($pair[0])
                $sw = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                try { $sw.Write($pair[1]) } finally { $sw.Dispose() }
            }
        } finally { $zip.Dispose() }
    }

    function script:Get-FileHashHex([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
}

AfterAll {
    if ($script:work -and (Test-Path -LiteralPath $script:work)) { Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Complete-LoaWordDocument -- contract that never needs Word' {
    It 'is exported with the documented parameters' {
        $cmd = Get-Command Complete-LoaWordDocument -ErrorAction Stop
        $cmd.Parameters.Keys | Should -Contain 'Path'
        $cmd.Parameters.Keys | Should -Contain 'TimeoutSeconds'
        $cmd.Parameters.Keys | Should -Contain 'SkipWord'
    }

    It 'returns Finalized=$false with a reason, and never throws, for a file that does not exist' {
        $r = Complete-LoaWordDocument -Path (Join-Path $script:work 'missing.docx')
        $r.Finalized | Should -BeFalse
        $r.Reason | Should -Match 'not found'
    }

    It '-SkipWord leaves the file byte-identical and reports the skip' {
        $p = Join-Path $script:work 'skip.docx'
        New-MinimalDocx -Path $p
        $before = Get-FileHashHex $p
        $r = Complete-LoaWordDocument -Path $p -SkipWord
        $r.Finalized | Should -BeFalse
        $r.Reason | Should -Match 'skipped'
        (Get-FileHashHex $p) | Should -BeExactly $before
    }

    It 'rejects a non-positive timeout at the parameter boundary (a zero timeout would report every refresh as hung)' {
        $attr = (Get-Command Complete-LoaWordDocument).Parameters['TimeoutSeconds'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }
        $attr | Should -Not -BeNullOrEmpty
        $attr.MinRange | Should -BeGreaterOrEqual 1
    }
}

Describe 'Invoke-LoaStagedReplace -- Word only ever touches a staging copy' {
    It 'on success the staging result replaces the original and no staging file remains' {
        $p = Join-Path $script:work 'staged-ok.docx'
        New-MinimalDocx -Path $p
        $r = InModuleScope DocxFinalize -Parameters @{ p = $p } {
            Invoke-LoaStagedReplace -Path $p -Action { param($staging) [IO.File]::WriteAllText($staging, 'REFRESHED'); 'OK' }
        }
        $r.Succeeded | Should -BeTrue
        [IO.File]::ReadAllText($p) | Should -BeExactly 'REFRESHED'
        @(Get-ChildItem -LiteralPath $script:work -Filter 'staged-ok*' | Where-Object { $_.Name -ne 'staged-ok.docx' }).Count | Should -Be 0
    }

    It 'on failure the original is byte-identical and the staging copy is removed' {
        $p = Join-Path $script:work 'staged-fail.docx'
        New-MinimalDocx -Path $p
        $before = Get-FileHashHex $p
        $r = InModuleScope DocxFinalize -Parameters @{ p = $p } {
            Invoke-LoaStagedReplace -Path $p -Action { param($staging) [IO.File]::WriteAllText($staging, 'HALF-WRITTEN'); throw 'word died' }
        }
        $r.Succeeded | Should -BeFalse
        $r.Reason | Should -Match 'word died'
        (Get-FileHashHex $p) | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:work -Filter 'staged-fail*' | Where-Object { $_.Name -ne 'staged-fail.docx' }).Count | Should -Be 0
    }

    It 'an action that returns anything but OK counts as a failure and leaves the original untouched' {
        $p = Join-Path $script:work 'staged-notok.docx'
        New-MinimalDocx -Path $p
        $before = Get-FileHashHex $p
        $r = InModuleScope DocxFinalize -Parameters @{ p = $p } {
            Invoke-LoaStagedReplace -Path $p -Action { param($staging) [IO.File]::WriteAllText($staging, 'X'); 'not ok' }
        }
        $r.Succeeded | Should -BeFalse
        (Get-FileHashHex $p) | Should -BeExactly $before
    }
}

Describe 'Stop-LoaWordProcess -- stops only a Word process this module started' {
    It 'never stops a process that is not WINWORD, even when handed its id' {
        $me = $PID
        InModuleScope DocxFinalize -Parameters @{ me = $me } {
            Stop-LoaWordProcess -ProcessIds @($me) -NotBefore ([datetime]::UtcNow.AddDays(-1))
        }
        (Get-Process -Id $me -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
    }

    It 'ignores ids that no longer exist and empty input' {
        { InModuleScope DocxFinalize { Stop-LoaWordProcess -ProcessIds @() -NotBefore ([datetime]::UtcNow) } } | Should -Not -Throw
        { InModuleScope DocxFinalize { Stop-LoaWordProcess -ProcessIds @(2147483000) -NotBefore ([datetime]::UtcNow) } } | Should -Not -Throw
    }

    It 'leaves a WINWORD process alone when it started BEFORE this call began (the ownership guard, reached by a mocked Word process)' {
        InModuleScope DocxFinalize {
            Mock Get-Process { [pscustomobject]@{ Id = 4242; ProcessName = 'WINWORD'; StartTime = (Get-Date).AddMinutes(-30) } }
            Mock Stop-Process { }
            Stop-LoaWordProcess -ProcessIds @(4242) -NotBefore ([datetime]::UtcNow.AddMinutes(-1))
            Should -Invoke Stop-Process -Times 0 -Exactly
        }
    }

    It 'stops a WINWORD process that started after this call began (the one the job recorded)' {
        InModuleScope DocxFinalize {
            Mock Get-Process { [pscustomobject]@{ Id = 4242; ProcessName = 'WINWORD'; StartTime = (Get-Date).AddSeconds(-5) } }
            Mock Stop-Process { }
            Stop-LoaWordProcess -ProcessIds @(4242) -NotBefore ([datetime]::UtcNow.AddMinutes(-1))
            Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $Id -eq 4242 }
        }
    }
}

Describe 'Complete-LoaWordDocument -- the Word refresh (LOA_TEST_WORD=1 only)' -Skip:($env:LOA_TEST_WORD -ne '1') {
    It 'fills the Table of Contents, clears the update-fields flag and the dirty marker, and stamps Word as the application' {
        $p = Join-Path $script:work 'word.docx'
        New-MinimalDocx -Path $p
        $r = Complete-LoaWordDocument -Path $p -TimeoutSeconds 120
        $r.Finalized | Should -BeTrue -Because $r.Reason
        $zip = [System.IO.Compression.ZipFile]::OpenRead($p)
        try {
            $read = { param($n) $e = $zip.GetEntry($n); if ($null -eq $e) { return '' }; $sr = New-Object System.IO.StreamReader($e.Open()); try { $sr.ReadToEnd() } finally { $sr.Dispose() } }
            (& $read 'word/settings.xml') | Should -Not -Match 'updateFields'
            (& $read 'word/document.xml') | Should -Not -Match 'w:dirty="true"'
            (& $read 'word/document.xml') | Should -Match 'Fixture heading'
            (& $read 'docProps/app.xml')  | Should -Match '<Application>Microsoft Office Word</Application>'
        } finally { $zip.Dispose() }
    }
}

Describe 'the two Word wrappers hand the document to Word after node succeeds (source pins)' {
    BeforeAll {
        $script:assess = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-AssessmentDoc.ps1" -Raw
        $script:remed  = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-RemediationDoc.ps1" -Raw
        # A call placed inside a finally (or catch) clause still runs when the guard above it
        # throws, so containment in the success branch is only half the proof.
        function script:Test-InsideFinallyOrCatch([System.Management.Automation.Language.Ast]$Node) {
            $n = $Node.Parent
            while ($null -ne $n) {
                if ($n -is [System.Management.Automation.Language.CatchClauseAst]) { return $true }
                if ($n -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $n.Finally -and
                    $Node.Extent.StartOffset -ge $n.Finally.Extent.StartOffset -and $Node.Extent.EndOffset -le $n.Finally.Extent.EndOffset) { return $true }
                $n = $n.Parent
            }
            return $false
        }
    }
    It 'M365-AssessmentDoc.ps1 imports the module and calls Complete-LoaWordDocument on the written docx' {
        $script:assess | Should -Match 'DocxFinalize\.psm1'
        $script:assess | Should -Match 'Complete-LoaWordDocument -Path \$docxPath'
    }
    It 'M365-RemediationDoc.ps1 imports the module and calls Complete-LoaWordDocument on the written docx' {
        $script:remed | Should -Match 'DocxFinalize\.psm1'
        $script:remed | Should -Match 'Complete-LoaWordDocument -Path \$docxPath'
    }
    It 'M365-AssessmentDoc.ps1 calls it INSIDE the $LASTEXITCODE -eq 0 branch (AST, not text order)' {
        # A textual "after the exit-code check" pin passes even when the call sits after the
        # whole if/else, i.e. also on a failed node run. The AST pins containment.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\postprocess\M365-AssessmentDoc.ps1", [ref]$null, [ref]$null)
        $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Complete-LoaWordDocument' }, $true)
        @($calls).Count | Should -Be 1
        $ifs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -match 'LASTEXITCODE\s+-eq\s+0' }, $true)
        @($ifs).Count | Should -Be 1
        $successBlock = $ifs[0].Clauses[0].Item2.Extent
        $callOffset = $calls[0].Extent.StartOffset
        $callOffset | Should -BeGreaterThan $successBlock.StartOffset
        $callOffset | Should -BeLessThan $successBlock.EndOffset
        (Test-InsideFinallyOrCatch $calls[0]) | Should -BeFalse
    }

    It 'M365-RemediationDoc.ps1 calls it only past the throwing $LASTEXITCODE -ne 0 guard (AST)' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\postprocess\M365-RemediationDoc.ps1", [ref]$null, [ref]$null)
        $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Complete-LoaWordDocument' }, $true)
        @($calls).Count | Should -Be 1
        $guards = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -match 'LASTEXITCODE\s+-ne\s+0' }, $true)
        @($guards).Count | Should -Be 1
        $throws = $guards[0].Clauses[0].Item2.FindAll({ param($n) $n -is [System.Management.Automation.Language.ThrowStatementAst] }, $true)
        @($throws).Count | Should -BeGreaterThan 0
        # The call must come AFTER the guard closes -- and must not sit inside it.
        $calls[0].Extent.StartOffset | Should -BeGreaterThan $guards[0].Extent.EndOffset
        # And it must not be reachable when node failed: nothing between the guard and the call
        # may reset the exit code path (the guard throws, so control never reaches the call),
        # and the call must not live in a finally/catch that the throw would still execute.
        $between = $ast.Extent.Text.Substring($guards[0].Extent.EndOffset, $calls[0].Extent.StartOffset - $guards[0].Extent.EndOffset)
        $between | Should -Not -Match 'LASTEXITCODE'
        (Test-InsideFinallyOrCatch $calls[0]) | Should -BeFalse
        # The guard itself must not be wrapped in a try whose finally could host the call.
        $enclosingTry = $guards[0].Parent
        while ($null -ne $enclosingTry -and $enclosingTry -isnot [System.Management.Automation.Language.TryStatementAst]) { $enclosingTry = $enclosingTry.Parent }
        if ($null -ne $enclosingTry -and $null -ne $enclosingTry.Finally) {
            ($calls[0].Extent.StartOffset -ge $enclosingTry.Finally.Extent.StartOffset -and $calls[0].Extent.EndOffset -le $enclosingTry.Finally.Extent.EndOffset) | Should -BeFalse
        }
    }
}

Describe 'Install-LoaDocxPackage -- installs the one pinned docx version under the repository root, or says why it could not' {
    BeforeAll {
        # npm is a program on a developer machine, may be absent on a runner, and a real one would reach the registry. The module's own `& npm` is answered
        # here by a function injected into the MODULE scope: a function defined in a test's scope is invisible to a module function, and a function in the
        # module's scope is what `& npm` resolves to, ahead of any program (both checked before this was built on). The shim records its arguments as one JSON
        # text per call, so the argument list is compared whole, and the folder it ran in. Its mode says what a call does: 'install' creates node_modules\docx
        # the way a working install does, 'fail' prints one line and writes one error line (as npm's stderr arrives through 2>&1: an error record, no exception)
        # and leaves nothing behind, 'throw' throws, 'exit0-nothing' exits 0 and leaves nothing behind, 'exit1-folder' creates the folder and exits 1.
        # A mode that creates the folder creates it under the -Root the test names and NEVER relative to the working directory: were the helper to run npm in
        # the wrong folder, the shim must not litter that folder (a mutant run once left an empty node_modules\docx in the scratch copy, and the node-based tests
        # that skip without docx then ran and failed).
        function script:Set-NpmShim {
            param([ValidateSet('install', 'fail', 'throw', 'exit0-nothing', 'exit1-folder')][string]$Mode, [string]$Root = '')
            InModuleScope DocxFinalize -Parameters @{ Mode = $Mode; Root = $Root } {
                $script:npmShimMode = $Mode
                $script:npmShimRoot = $Root
                $script:npmShimCalls = [System.Collections.Generic.List[string]]::new()
                $script:npmShimFolders = [System.Collections.Generic.List[string]]::new()
                function script:npm {
                    $script:npmShimCalls.Add((ConvertTo-Json -InputObject @($args | ForEach-Object { "$_" }) -Compress))
                    $script:npmShimFolders.Add((Get-Location).Path)
                    $folder = ''
                    if ($script:npmShimRoot) { $folder = Join-Path $script:npmShimRoot 'node_modules\docx' }
                    switch ($script:npmShimMode) {
                        'install' { if ($folder) { $null = New-Item -ItemType Directory -Path $folder -Force }; $global:LASTEXITCODE = 0; 'added 1 package' }
                        'fail' { $global:LASTEXITCODE = 1; 'npm WARN registry is slow'; Write-Error 'npm ERR! the registry could not be reached' -ErrorAction Continue }
                        'throw' { throw 'npm exploded' }
                        'exit0-nothing' { $global:LASTEXITCODE = 0; 'up to date' }
                        'exit1-folder' { if ($folder) { $null = New-Item -ItemType Directory -Path $folder -Force }; $global:LASTEXITCODE = 1; 'npm WARN something odd' }
                    }
                }
            }
        }

        function script:Remove-NpmShim {
            InModuleScope DocxFinalize {
                Remove-Item -Path Function:\npm -ErrorAction SilentlyContinue
                Remove-Variable -Name npmShimMode, npmShimRoot, npmShimCalls, npmShimFolders -Scope Script -ErrorAction SilentlyContinue
            }
        }

        function script:Get-NpmShimCall { @(InModuleScope DocxFinalize { $script:npmShimCalls.ToArray() }) }
        function script:Get-NpmShimFolder { @(InModuleScope DocxFinalize { $script:npmShimFolders.ToArray() }) }

        # A fake repository root in a temp folder: never the real node_modules.
        function script:New-DocxRoot {
            param([switch]$WithDocx, [switch]$WithOtherPackage)
            $root = Join-Path $script:work ('root-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            $null = New-Item -ItemType Directory -Path $root -Force
            if ($WithDocx) { $null = New-Item -ItemType Directory -Path (Join-Path $root 'node_modules\docx') -Force }
            if ($WithOtherPackage) { $null = New-Item -ItemType Directory -Path (Join-Path $root 'node_modules\some-other-package') -Force }
            return $root
        }

        # The depth of the MODULE's own location stack. A location stack belongs to a session state, so a Push-Location made inside the module cannot be seen
        # from a test's scope; and @(Get-Location -Stack).Count reads 1 whatever the depth, because the stack is ONE object (a count taken that way could not
        # fail). A helper that put the folder back with Set-Location and left its push on the stack would read as balanced from the test's scope. The depth
        # must read as a number or the function throws: a missing reading must never compare equal to another missing reading.
        function script:Get-DocxModuleStackDepth {
            $depth = InModuleScope DocxFinalize { (Get-Location -Stack).Count }
            if ($depth -isnot [int]) { throw "the module's location stack depth did not read as a number: [$depth]" }
            return $depth
        }

        # Runs the helper the way a wrapper does and returns everything a caller could see: what it returned, every console line with its colour, anything
        # on the error stream, the exception, whether the caller's location came back and how deep the module's own location stack was before and after.
        function script:Invoke-DocxInstall {
            param([Parameter(Mandatory)][string]$Root)
            $before = (Get-Location).Path
            $stackBefore = Get-DocxModuleStackDepth
            $lines = [System.Collections.Generic.List[object]]::new()
            $results = [System.Collections.Generic.List[object]]::new()
            $errorsSeen = [System.Collections.Generic.List[object]]::new()
            $thrown = $null
            try {
                Install-LoaDocxPackage -RepositoryRoot $Root *>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.InformationRecord]) {
                        $color = ''
                        $text = "$($_.MessageData)"
                        if ($_.MessageData -is [System.Management.Automation.HostInformationMessage]) { $color = "$($_.MessageData.ForegroundColor)"; $text = $_.MessageData.Message }
                        $lines.Add([pscustomobject]@{ Text = $text; Color = $color })
                    }
                    elseif ($_ -is [System.Management.Automation.ErrorRecord]) { $errorsSeen.Add($_) }
                    else { $results.Add($_) }
                }
            }
            catch { $thrown = $_ }
            $stackAfter = Get-DocxModuleStackDepth
            return @{
                Results = @($results); Lines = @($lines); Errors = @($errorsSeen); Thrown = $thrown
                LocationRestored = ((Get-Location).Path -eq $before)
                StackBefore = $stackBefore; StackAfter = $stackAfter; StackBalanced = ($stackAfter -eq $stackBefore)
            }
        }
    }

    BeforeEach {
        $lastExit = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
        $script:savedExit = if ($lastExit) { $lastExit.Value } else { $null }
    }

    AfterEach {
        Remove-NpmShim
        if ($null -ne $script:savedExit) { $global:LASTEXITCODE = $script:savedExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue }
    }

    It 'is one of the two exported functions, with a mandatory -RepositoryRoot, and the module exports nothing else' {
        $names = @((Get-Module DocxFinalize).ExportedFunctions.Keys | Sort-Object)
        ($names -join ',') | Should -Be 'Complete-LoaWordDocument,Install-LoaDocxPackage'
        $parameter = (Get-Command Install-LoaDocxPackage).Parameters['RepositoryRoot']
        $parameter | Should -Not -BeNullOrEmpty
        $attribute = @($parameter.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })[0]
        $attribute.Mandatory | Should -BeOfType ([bool])
        $attribute.Mandatory | Should -Be $true
    }

    It 'does nothing when node_modules\docx already exists: Available, no npm call, nothing printed' {
        $root = New-DocxRoot -WithDocx
        Set-NpmShim -Mode install -Root $root
        $run = Invoke-DocxInstall -Root $root
        $run.Thrown | Should -BeNullOrEmpty
        $run.Results.Count | Should -Be 1 -Because 'the helper returns one object and nothing else reaches the pipeline'
        $run.Results[0].Available | Should -BeOfType ([bool])
        $run.Results[0].Available | Should -Be $true
        $run.Results[0].Reason | Should -Be 'docx is already installed'
        (Get-NpmShimCall).Count | Should -Be 0 -Because 'a package that is present is never installed again'
        $run.Lines.Count | Should -Be 0
        $run.Errors.Count | Should -Be 0
    }

    It 'installs the pinned version when docx is missing: one npm call, exactly install --no-save docx@9.6.1, run in the repository root, location restored' {
        $root = New-DocxRoot
        Set-NpmShim -Mode install -Root $root
        $run = Invoke-DocxInstall -Root $root
        $run.Thrown | Should -BeNullOrEmpty
        $run.Results.Count | Should -Be 1 -Because 'the helper returns one object and nothing else reaches the pipeline'
        $run.Results[0].Available | Should -BeOfType ([bool])
        $run.Results[0].Available | Should -Be $true
        $run.Results[0].Reason | Should -Be 'installed docx@9.6.1'
        $calls = @(Get-NpmShimCall)
        $calls.Count | Should -Be 1 -Because 'the npm shim ran once, a real npm never'
        $calls[0] | Should -Be '["install","--no-save","docx@9.6.1"]' -Because 'the argument list is install, --no-save and the pinned package, in that order and nothing else'
        $folders = @(Get-NpmShimFolder)
        $folders[0] | Should -Be (Resolve-Path -LiteralPath $root).Path -Because 'npm runs in the repository root, where the generators find node_modules'
        $run.Lines.Count | Should -Be 1
        $run.Lines[0].Text | Should -Be '  Installing required Node package: docx@9.6.1...'
        $run.Lines[0].Color | Should -Be 'DarkYellow'
        $run.Errors.Count | Should -Be 0
        $run.LocationRestored | Should -BeTrue
        $run.StackBalanced | Should -BeTrue -Because "the install pushes the repository root onto the module's own location stack and must pop it (depth $($run.StackBefore) before, $($run.StackAfter) after)"
    }

    It 'installs when node_modules exists but holds no docx (the probe is the docx folder, not node_modules)' {
        $root = New-DocxRoot -WithOtherPackage
        Set-NpmShim -Mode install -Root $root
        $run = Invoke-DocxInstall -Root $root
        $run.Results[0].Available | Should -Be $true
        (Get-NpmShimCall).Count | Should -Be 1
    }

    It 'reports a failed install without writing an error: Available is false, Reason is the manual-install sentence, npm''s own output is printed in dark red' {
        $root = New-DocxRoot
        Set-NpmShim -Mode fail
        $run = Invoke-DocxInstall -Root $root
        $run.Thrown | Should -BeNullOrEmpty
        $run.Results.Count | Should -Be 1
        $run.Results[0].Available | Should -BeOfType ([bool])
        $run.Results[0].Available | Should -Be $false
        $run.Results[0].Reason | Should -Be "Failed to install 'docx@9.6.1' npm package. Run 'npm install --no-save docx@9.6.1' manually in $root then retry."
        $calls = @(Get-NpmShimCall)
        $calls.Count | Should -Be 1
        $ranArguments = @($calls[0] | ConvertFrom-Json)
        $ranArguments.Count | Should -Be 3
        $run.Results[0].Reason | Should -BeLike "*Run 'npm $($ranArguments -join ' ')' manually in*" -Because 'the sentence tells the user to run the very command this function ran, --no-save included: a plain npm install saves by default and writes the package.json this repository does not track'
        $run.Lines.Count | Should -Be 2
        $run.Lines[0].Color | Should -Be 'DarkYellow'
        $run.Lines[1].Color | Should -Be 'DarkRed'
        $run.Lines[1].Text | Should -Match 'npm WARN registry is slow' -Because 'npm''s output line is printed'
        $run.Lines[1].Text | Should -Match 'npm ERR! the registry could not be reached' -Because 'npm''s error line arrives through 2>&1 and is printed with it, not left on the error stream'
        $run.Errors.Count | Should -Be 0 -Because 'the helper writes no error of its own: it returns the result, and the wrapper raises the failure from its own script, as the install block it replaces did'
        $run.LocationRestored | Should -BeTrue
        $run.StackBalanced | Should -BeTrue -Because "the install pushes the repository root onto the module's own location stack and must pop it (depth $($run.StackBefore) before, $($run.StackAfter) after)"
    }

    It 'decides by the folder, not by npm''s exit code: exit 1 with the folder present is Available, exit 0 without it is not' -ForEach @(
        @{ Mode = 'exit1-folder'; Expected = $true }
        @{ Mode = 'exit0-nothing'; Expected = $false }
    ) {
        $root = New-DocxRoot
        Set-NpmShim -Mode $Mode -Root $root
        $run = Invoke-DocxInstall -Root $root
        $run.Thrown | Should -BeNullOrEmpty
        $run.Results[0].Available | Should -BeOfType ([bool])
        $run.Results[0].Available | Should -Be $Expected
    }

    It 'lets an exception from npm reach the caller, and puts the caller back in its own folder first' {
        $root = New-DocxRoot
        Set-NpmShim -Mode throw
        $run = Invoke-DocxInstall -Root $root
        $run.Thrown | Should -Not -BeNullOrEmpty
        $run.Thrown.Exception.Message | Should -Be 'npm exploded'
        $run.Results.Count | Should -Be 0
        (Get-NpmShimCall).Count | Should -Be 1
        $run.LocationRestored | Should -BeTrue -Because 'the working directory changes for the install and must come back even when npm throws'
        $run.StackBalanced | Should -BeTrue -Because "the push must be popped even when npm throws (depth $($run.StackBefore) before, $($run.StackAfter) after)"
    }

    It 'lets a missing npm reach the caller as a CommandNotFoundException, with the location restored (no shim: PATH holds an empty folder only)' {
        # npm_config_offline is belt and braces: were the real npm ever found, it could not reach a registry.
        $root = New-DocxRoot
        $emptyBin = Join-Path $script:work ('emptybin-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $null = New-Item -ItemType Directory -Path $emptyBin -Force
        $savedPath = $env:PATH
        $savedOffline = $env:npm_config_offline
        $env:PATH = $emptyBin
        $env:npm_config_offline = 'true'
        try { $run = Invoke-DocxInstall -Root $root }
        finally {
            $env:PATH = $savedPath
            if ($null -ne $savedOffline) { $env:npm_config_offline = $savedOffline } else { Remove-Item -Path Env:npm_config_offline -ErrorAction SilentlyContinue }
        }
        $run.Thrown | Should -Not -BeNullOrEmpty -Because 'a missing npm is an error the caller must see, not an empty answer'
        $run.Thrown.Exception | Should -BeOfType ([System.Management.Automation.CommandNotFoundException])
        $run.Results.Count | Should -Be 0
        $run.LocationRestored | Should -BeTrue
        $run.StackBalanced | Should -BeTrue -Because "the push must be popped even when npm is not there (depth $($run.StackBefore) before, $($run.StackAfter) after)"
    }

    It 'stops at a root that does not exist before any npm call, even when the global error preference is Continue' {
        # A module function reads the GLOBAL preference, never the calling script's own, so the helper sets 'Stop' for itself. Without that, Push-Location would
        # write a non-terminating error and npm would run in the caller's own folder.
        $missing = Join-Path $script:work ('missing-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Set-NpmShim -Mode fail
        $preference = $global:ErrorActionPreference
        $global:ErrorActionPreference = 'Continue'
        try { $run = Invoke-DocxInstall -Root $missing }
        finally { $global:ErrorActionPreference = $preference }
        $run.Thrown | Should -Not -BeNullOrEmpty -Because 'a Push-Location that finds no folder stops the helper'
        (Get-NpmShimCall).Count | Should -Be 0 -Because 'npm must never run in the caller''s own folder'
        $run.LocationRestored | Should -BeTrue
    }

    It 'still reports a failed install, with npm''s own output printed, when the session has $PSNativeCommandUseErrorActionPreference on and npm exits non-zero (a real stand-in program: an exit code set by a function never raises that exception)' -Skip:(-not $IsWindows) {
        # With the setting on, a native command's non-zero exit is an exception under 'Stop', and the helper runs under its own 'Stop': without the helper's own
        # $PSNativeCommandUseErrorActionPreference = $false the exception would leave before the folder check, npm's output and the manual-install sentence.
        # A function cannot raise it, so npm is answered by a real program: npm.cmd in a folder placed first on PATH. It leaves a marker, so the test knows the
        # stand-in ran and a real npm did not (npm_config_offline is belt and braces). A .cmd file is the stand-in, so the test runs on Windows only.
        $root = New-DocxRoot
        $bin = Join-Path $script:work ('nativebin-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $null = New-Item -ItemType Directory -Path $bin -Force
        $marker = Join-Path $bin 'npm-ran.txt'
        $standIn = @('@echo off', "echo ran> `"$marker`"", 'echo npm WARN registry is slow', 'echo npm ERR! the registry could not be reached 1>&2', 'exit /b 1') -join "`r`n"
        [System.IO.File]::WriteAllText((Join-Path $bin 'npm.cmd'), ($standIn + "`r`n"))
        $savedPath = $env:PATH
        $savedOffline = $env:npm_config_offline
        # The VALUE, not the variable: Get-Variable returns the live variable, whose .Value follows the assignment below, so a restore from it would restore nothing.
        $hadSetting = $null -ne (Get-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue)
        $settingBefore = if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference } else { $null }
        $control = $null
        $standInRanForControl = $false
        try {
            $env:PATH = $bin + [System.IO.Path]::PathSeparator + $savedPath
            $env:npm_config_offline = 'true'
            $global:PSNativeCommandUseErrorActionPreference = $true
            # CONTROL: the setting is live in this session, so a plain call of the same program throws under 'Stop'.
            try { & { $ErrorActionPreference = 'Stop'; & npm install --no-save docx@9.6.1 2>&1 | Out-Null } }
            catch { $control = $_ }
            $standInRanForControl = Test-Path -LiteralPath $marker
            Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
            $run = Invoke-DocxInstall -Root $root
        }
        finally {
            $env:PATH = $savedPath
            if ($null -ne $savedOffline) { $env:npm_config_offline = $savedOffline } else { Remove-Item -Path Env:npm_config_offline -ErrorAction SilentlyContinue }
            if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference = $settingBefore }
            else { Remove-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue }
        }
        $standInRanForControl | Should -BeTrue -Because 'non-vacuity: the stand-in program is what npm resolved to'
        $control | Should -Not -BeNullOrEmpty -Because 'the setting is live in this session, so the control call must throw'
        $control.Exception.Message | Should -Match 'non-zero exit code'
        $run.Thrown | Should -BeNullOrEmpty -Because 'the helper turns the setting off for itself, so npm''s non-zero exit never throws and the folder decides'
        (Test-Path -LiteralPath $marker) | Should -BeTrue -Because 'the stand-in program ran inside the helper too'
        $run.Results.Count | Should -Be 1
        $run.Results[0].Available | Should -BeOfType ([bool])
        $run.Results[0].Available | Should -Be $false
        $run.Results[0].Reason | Should -Be "Failed to install 'docx@9.6.1' npm package. Run 'npm install --no-save docx@9.6.1' manually in $root then retry."
        $run.Lines.Count | Should -Be 2
        $run.Lines[1].Color | Should -Be 'DarkRed'
        $run.Lines[1].Text | Should -Match 'npm WARN registry is slow'
        $run.Lines[1].Text | Should -Match 'npm ERR! the registry could not be reached'
        $run.Errors.Count | Should -Be 0
        $run.LocationRestored | Should -BeTrue
        $run.StackBalanced | Should -BeTrue -Because "the push must be popped (depth $($run.StackBefore) before, $($run.StackAfter) after)"
        ($null -ne (Get-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue)) | Should -Be $hadSetting -Because 'the setting exists after the test exactly when it existed before'
        if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference | Should -Be $settingBefore -Because 'the test puts the setting back as it found it' }
    }

    It 'the stack probe sees a push made inside the module, which the test scope''s own location stack never shows: the measure behind the StackBalanced assertions can report an imbalance' {
        $depthBefore = Get-DocxModuleStackDepth
        $outsideBefore = (Get-Location -Stack).Count
        InModuleScope DocxFinalize { Push-Location -LiteralPath ([System.IO.Path]::GetTempPath()) }
        try {
            (Get-DocxModuleStackDepth) | Should -Be ($depthBefore + 1) -Because 'the probe reads the module''s own stack'
            (Get-Location -Stack).Count | Should -Be $outsideBefore -Because 'a push made inside the module is invisible from the test''s scope, which is why a count taken there could not fail'
        }
        finally { InModuleScope DocxFinalize { Pop-Location } }
        (Get-DocxModuleStackDepth) | Should -Be $depthBefore
    }
}

Describe 'the docx pin -- one exact version in one constant, equal to the packaging contract' {
    BeforeAll {
        $script:pinRepo = (Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
        $pinContract = Get-Content -LiteralPath (Join-Path $script:pinRepo 'packaging\loa-runtime-contract.json') -Raw | ConvertFrom-Json -AsHashtable
        $script:contractDocx = [string]$pinContract.nodeTestDependencies.docx
        $script:modulePin = InModuleScope DocxFinalize { $script:LoaDocxPin }
        $script:moduleText = Get-Content -LiteralPath (Join-Path $script:pinRepo 'modules\DocxFinalize.psm1') -Raw
    }

    It 'is ONE exact version: docx@ then major.minor.patch, no range operator' {
        $script:modulePin | Should -Match '^docx@\d+\.\d+\.\d+$'
    }

    It 'equals nodeTestDependencies.docx of packaging/loa-runtime-contract.json, so the shipped install and the tested build are one version' {
        $script:contractDocx | Should -Match '^\d+\.\d+\.\d+$' -Because 'non-vacuity: the contract names an exact version too'
        $script:modulePin | Should -Be ('docx@' + $script:contractDocx)
    }

    It 'is written once in modules/DocxFinalize.psm1: one assignment, and no other docx@version in the file' {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:moduleText, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $assignments = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:LoaDocxPin' }, $true))
        $assignments.Count | Should -Be 1
        [regex]::Matches($script:moduleText, 'docx@\d').Count | Should -Be 1 -Because 'the install command and the manual-install sentence read the constant, never a second literal'
    }

    It '<File> quotes the pin as an exact version and not the old range, and a manual-install hint tells the reader to install it with --no-save' -ForEach @(
        @{ File = 'tests\JsSuite.Tests.ps1'; Hint = 'npm install --no-save docx@' }
        @{ File = 'tests\js\helpers\cli.js'; Hint = 'npm install --no-save docx@' }
        @{ File = '.github\workflows\pester.yml'; Hint = '' }
    ) {
        $text = Get-Content -LiteralPath (Join-Path $script:pinRepo $File) -Raw
        $text | Should -Not -Match 'docx@\^' -Because 'the wrappers install one exact version, so a hint that names a range sends a developer to a different build'
        $text | Should -Match ('docx@' + [regex]::Escape($script:contractDocx) + '(?![\d.])')
        if ($Hint) {
            # The hint is the sentence a developer reads and runs. The wrappers install with --no-save because package.json is not tracked, and a plain
            # npm install saves by default: it would write the package.json (and a lock file) the helper avoids.
            $text | Should -Match ([regex]::Escape($Hint + $script:contractDocx) + '(?![\d.])') -Because 'the hint tells the reader to run npm install --no-save with the pinned version'
            $text | Should -Not -Match 'npm install docx@' -Because 'a hint without --no-save writes a package.json the repository does not track'
        }
    }
}

Describe 'the two Word wrappers install docx through the shared helper and keep no install block of their own (source pins)' {
    BeforeAll {
        $script:wrapperRepo = (Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
        function script:Get-WrapperSource {
            param([string]$Name)
            $path = Join-Path $script:wrapperRepo "postprocess\$Name"
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
            if (@($errors).Count -gt 0) { throw "$Name does not parse: $(@($errors)[0].Message)" }
            return @{ Ast = $ast; Text = (Get-Content -LiteralPath $path -Raw) }
        }
    }

    It '<Script> holds no install block: no npm call, no npm install text, no node_modules probe, no docx pin variable' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $source = Get-WrapperSource $Script
        $npmCalls = @($source.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -match '^(?i)npm(\.cmd|\.ps1)?$' }, $true))
        $npmCalls.Count | Should -Be 0 -Because 'npm runs inside Install-LoaDocxPackage and nowhere else'
        $source.Text | Should -Not -Match '(?i)npm\s+install'
        $source.Text | Should -Not -Match 'node_modules'
        $source.Text | Should -Not -Match 'docxPin|docxModulePath|npmOut'
        $source.Text | Should -Not -Match 'KEEP IN SYNC with docx'
    }

    It '<Script> calls Install-LoaDocxPackage once with -RepositoryRoot $repoRoot, keeps the answer, and stops with its Reason before node starts when docx is not Available' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = (Get-WrapperSource $Script).Ast
        $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Install-LoaDocxPackage' }, $true))
        $calls.Count | Should -Be 1
        $elements = @($calls[0].CommandElements)
        $elements.Count | Should -Be 3
        $elements[1] | Should -BeOfType ([System.Management.Automation.Language.CommandParameterAst])
        $elements[1].ParameterName | Should -Be 'RepositoryRoot'
        $elements[2].Extent.Text | Should -Be '$repoRoot'
        $assignment = $calls[0].Parent
        while ($null -ne $assignment -and $assignment -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { $assignment = $assignment.Parent }
        $assignment | Should -Not -BeNullOrEmpty -Because 'the helper''s answer is kept and read'
        $assignment.Left.Extent.Text | Should -Be '$docxInstall'

        $guards = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and ($n.Clauses[0].Item1.Extent.Text -replace '\s+', ' ') -eq '-not $docxInstall.Available' }, $true))
        $guards.Count | Should -Be 1
        $guards[0].Clauses.Count | Should -Be 1
        $guards[0].ElseClause | Should -BeNullOrEmpty
        $guards[0].Extent.StartOffset | Should -BeGreaterThan $assignment.Extent.EndOffset -Because 'the answer is read after the call'
        $body = $guards[0].Clauses[0].Item2
        $writeErrors = @($body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Write-Error' }, $true))
        $writeErrors.Count | Should -Be 1
        $writeErrors[0].Extent.Text | Should -Be 'Write-Error $docxInstall.Reason' -Because 'the wrapper writes the error from its own scope, where its $ErrorActionPreference = ''Stop'' makes it stop the run'
        $returns = @($body.FindAll({ param($n) $n -is [System.Management.Automation.Language.ReturnStatementAst] }, $true))
        $returns.Count | Should -Be 1
        $returns[0].Extent.StartOffset | Should -BeGreaterThan $writeErrors[0].Extent.StartOffset

        $nodeCalls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'node' }, $true))
        $nodeCalls.Count | Should -Be 1
        $nodeCalls[0].Extent.StartOffset | Should -BeGreaterThan $guards[0].Extent.EndOffset -Because 'node starts only when the guard let the script through'
    }

    It '<Script> writes $ErrorActionPreference exactly once, as ''Stop'' at the top of its own script scope and before the install call: the Write-Error after a failed install relies on it, and a module function never sees it' -ForEach @(
        @{ Script = 'M365-AssessmentDoc.ps1' }
        @{ Script = 'M365-RemediationDoc.ps1' }
    ) {
        $ast = (Get-WrapperSource $Script).Ast
        # EVERY write to the preference, whatever the value or the scope prefix, and Set-Variable / New-Variable / sv / set by name. A later 'Continue' before the
        # install call would make the Write-Error after a failed install return quietly, and the orchestrator logs a script that throws nothing as generated.
        $writes = @($ast.FindAll({ param($n)
                    ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -match '(?i)^\$((global|script|local|private):)?ErrorActionPreference$') -or
                    ($n -is [System.Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -match '(?i)^(Set-Variable|New-Variable|sv|set)$' -and $n.Extent.Text -match '(?i)ErrorActionPreference') }, $true))
        $writes.Count | Should -Be 1 -Because 'one write, the Stop at the top: any other write could turn the failed-install Write-Error into a quiet return'
        $writes[0] | Should -BeOfType ([System.Management.Automation.Language.AssignmentStatementAst])
        $writes[0].Left.Extent.Text | Should -Be '$ErrorActionPreference'
        $writes[0].Right.Extent.Text | Should -Be "'Stop'"
        $writes[0].Parent | Should -BeOfType ([System.Management.Automation.Language.NamedBlockAst]) -Because 'the assignment is a top-level statement of the script, not inside a function or a condition'
        [object]::ReferenceEquals($writes[0].Parent.Parent, $ast) | Should -BeTrue
        $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Install-LoaDocxPackage' }, $true))
        $calls.Count | Should -Be 1
        $writes[0].Extent.EndOffset | Should -BeLessThan $calls[0].Extent.StartOffset -Because 'the preference is in force before the helper is called'
    }
}
