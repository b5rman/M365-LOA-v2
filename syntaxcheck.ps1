$files = @(
    'D:\Claude License Optimisation\M365-LOA.ps1',
    'D:\Claude License Optimisation\M365-Heatmap.ps1',
    'D:\Claude License Optimisation\M365-AssessmentDoc.ps1',
    'D:\Claude License Optimisation\M365-SummaryXLS.ps1',
    'D:\Claude License Optimisation\App registration\LOA-App-Registration-Setup.ps1'
)
foreach ($f in $files) {
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$errors)
    if ($errors.Count -eq 0) {
        Write-Host "PASS: $f — 0 syntax errors"
    } else {
        Write-Host "FAIL: $f — $($errors.Count) errors:"
        foreach ($e in $errors) {
            Write-Host "  Line $($e.Extent.StartLineNumber): $($e.Message)"
        }
    }
}
