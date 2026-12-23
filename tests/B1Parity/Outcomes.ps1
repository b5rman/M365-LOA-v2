# Prices are annual EUR, in synthetic position order. Derived once by running
# 69c983a with the original reply and the same policy with ordinary group reads.
# These historical amounts also bind the 9bab5c6 runs. Core exercises both Git pins.
# The twin supplies the full expected record. These literals independently pin money.
function Assert-B1Outcome($Schedule,$Actual,[switch]$Readable) {
    $excluded = @(294.72d,0,273.96d,316.32d,76.44d,0,0,0,277.44d,0)
    $released = @(371.64d,76.32d,273.96d,393.24d,76.44d,0,32.76d,70.08d,354.36d,0)
    $included = @(294.72d,0,350.88d,316.32d,76.44d,0,32.76d,0,277.44d,76.32d)
    $none = @(0,0,0,0,0,0,0,0,0,0)
    $charged = @(0,0,0,0,76.92d,0,0,0,0,0)
    $defender = @(371.64d,371.64d,350.88d,371.64d,76.44d,58.68d,226.56d,91.44d,33.60d,0)
    $compliance=$none
    $assessed=6
    $additional=272.52d
    switch ($Schedule) {
        { $_ -in 'LargeOut','ContinuedOut' } {
            if ($Readable) { $savings=$released; $committed=722.04d }
            else { $savings=$excluded; $committed=645.12d; $compliance=$charged }
        }
        LargeIn {
            $compliance=$charged
            if ($Readable) { $savings=$included; $committed=722.04d }
            else { $savings=@(294.72d,0,273.96d,316.32d,76.44d,0,32.76d,0,277.44d,0); $committed=645.12d }
        }
        ContinuedIn {
            if ($Readable) {
                $savings=$included; $committed=722.04d; $compliance=$charged
                $Actual.Stamps[1].MatchedScopedCaPolicy | Should -BeTrue
                $Actual.Rows[1].Producer | Should -Not -Contain 260
            } else {
                $savings=@(371.64d,76.32d,350.88d,393.24d,76.44d,0,32.76d,70.08d,354.36d,76.32d)
                $committed=798.96d
            }
        }
        Paging {
            # Policy labels and scoped membership change. Every amount stays fixed.
            $savings=@(294.72d,294.72d,273.96d,294.72d,76.44d,58.68d,226.56d,91.44d,33.60d,0)
            $compliance=@(0,0,0,0,76.92d,76.92d,76.92d,0,76.92d,0)
            $assessed=10; $committed=1461.12d; $additional=379.32d
        }
        { $_ -in 'DefenderTarget','DefenderException' } {
            $assessed=10; $additional=379.32d
            if ($Readable) {
                $savings=$defender; $committed=1768.80d
                $Actual.Stamps[2].MdoPolicyCoverage | Should -BeExactly 'SafeLinks:Scope'
                $Actual.Stamps[3].MdoPolicyCoverage | Should -BeNullOrEmpty
            } elseif ($Schedule -eq 'DefenderTarget') {
                $savings=@(371.64d,371.64d,371.64d,371.64d,76.44d,58.68d,226.56d,91.44d,33.60d,0)
                $committed=1789.56d
            } else {
                $savings=@(371.64d,371.64d,350.88d,350.88d,76.44d,58.68d,226.56d,91.44d,33.60d,0)
                $committed=1748.04d
            }
        }
        default { throw "No O1 declaration for $Schedule" }
    }
    $Actual.Rows.Count | Should -Be 10
    foreach ($n in 0..9) {
        $why="$Schedule position $($n+1), readable=$Readable"
        ConvertTo-B1Money $Actual.Rows[$n].Savings | Should -Be $savings[$n] -Because $why
        ConvertTo-B1Money $Actual.Rows[$n].Compliance | Should -Be $compliance[$n] -Because $why
    }
    $Actual.Assessed | Should -Be $assessed
    ConvertTo-B1Money $Actual.Committed | Should -Be $committed
    ConvertTo-B1Money $Actual.Additional | Should -Be $additional
}
