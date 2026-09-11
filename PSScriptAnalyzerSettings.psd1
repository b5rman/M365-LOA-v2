@{
    IncludeDefaultRules = $true
    # LOA deliberately uses host progress output and established helper names.
    # Keep correctness and security diagnostics; these style rules conflict with repository conventions.
    ExcludeRules = @('PSAvoidUsingWriteHost', 'PSUseApprovedVerbs')
}
