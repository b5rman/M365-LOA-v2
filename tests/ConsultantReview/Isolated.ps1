function Invoke-IsolatedPlanReview($Tree,[scriptblock]$Action,[hashtable]$Parameters) {
    # Secure loads dependencies globally. Keep them inside a disposable runspace
    # and make the archive checks available there even when Secure runs first.
    $shell=[powershell]::Create()
    try {
        $null=$shell.AddScript({
            param($root)
            $ErrorActionPreference='Stop'
            Import-Module ImportExcel -RequiredVersion 7.8.10 -Global
            $review=Import-Module "$root/modules/ConsultantReview.psm1" -DisableNameChecking -Global -PassThru
            Import-Module "$root/modules/ConsultantReviewWorkbook.psm1" -DisableNameChecking -Global
        }).AddArgument($Tree).AddStatement()
        $null=$shell.AddScript($Action.ToString()).AddParameters($Parameters)
        $out=$shell.Invoke()
        if ($shell.HadErrors) { throw $shell.Streams.Error[0] }
        $out
    } finally { $shell.Dispose() }
}
