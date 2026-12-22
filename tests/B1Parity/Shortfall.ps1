# Offline schedule definitions. Use Roles for its group holder at position 1,
# direct holder at 3 and guest at 4. Keep these separate from the O1 twins.
function Get-B1ShortfallSchedules {
    'RoleGeneralOut','RoleGeneralIn','RoleRiskOut','RoleRiskIn','RoleClaims','RoleOnlyClaims','RoleLowClaims','RoleBundleClaims','RoleLowBundleClaims',
    'GroupGeneralIn','GroupGeneralOut','GroupRiskIn','GroupRiskOut',
    'Eligible','Activated','LinksTarget','LinksException','Preset','Attachment','Phish','BuiltIn',
    'DefenderCards','IntuneMailIn','IntuneMailOut','IntuneIn','IntuneOut','GovEligibility','GovAssignment','GovApprover','GovProofEligibility','GovProofAssignment','GovProofApprover','GovSettled','ReversePim','ReverseApprover'
}

function Get-B1ShortfallStack($Schedule,$Position,$Shape) {
    if ($Schedule -like 'Role*BundleClaims' -and $Position -eq 6) {
        return @{ Skus=@('EXCHANGESTANDARD','OFFICESUBSCRIPTION'); Family='Business' }
    }
    if ($Schedule -like 'Role*Claims' -or $Schedule -match '^(Gov|Reverse|Eligible|Activated)') {
        switch ($Position) {
            2 { return @{ Hold=($Schedule -ne 'RoleClaims'); MailboxMb=$(if($Schedule -eq 'RoleClaims'){10}else{46000}); Skus=@('SPE_E3','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE'); TeamsDesktop=$true } }
            5 { return @{ Skus=@('EXCHANGESTANDARD','O365_BUSINESS'); Family='Business' } }
            6 { return @{ Skus=@('AAD_PREMIUM_P2') } }
            8 { return @{ Skus=@('AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE') } }
        }
    }
    if ($Schedule -eq 'DefenderCards') {
        switch ($Position) {
            1 { return @{ Skus=@('SPE_E5') } }
            2 { return @{ Skus=@('SPE_E5'); Shared=$true; MailboxMb=53000 } }
            3 { return @{ Skus=@('SPE_E5'); Shared=$true } }
            4 { return @{ Skus=@('SPE_E5') } }
            5 { return @{ Skus=@('SPB'); TeamsDesktop=$true } }
            6 { return @{ Skus=@('SPE_E5'); MailOnly=$true } }
            7 { return @{ Skus=@('SPE_E5') } }
            8 { return @{ Skus=@('SPE_E5'); MailboxMb=45000 } }
        }
    }
    if ($Schedule -like 'IntuneMail*' -and $Position -eq 6) {
        return @{ Skus=@('Microsoft_365_E3_(no_Teams)'); MailOnly=$true; MailboxMb=53000 }
    }
    if ($Schedule -like 'Intune*') {
        switch ($Position) {
            2 { return @{ Skus=@('INTUNE_A') } }
            5 { return @{ Skus=@('SPB'); TeamsDesktop=$true } }
            6 { return @{ Skus=@('SPE_E3'); MailOnly=$true; MailboxMb=53000 } }
        }
    }
    Get-B1Stack $Position $Shape
}

function Set-B1ShortfallDirectory($Directory,$Schedule) {
    $Directory.Policies.Clear()
    if ($Schedule -like 'Role*') {
        $Directory.AdminRolesComplete=$true
        $Directory.Groups.roleMembers.Mode='OK'
        $Directory.Groups.roleMembers.Members=@(1)
    }
    if ($Schedule -match '^(Role|Group)(General|Risk)(In|Out)$') {
        $role=$Matches[1] -eq 'Role'
        $risk=$Matches[2] -eq 'Risk'
        $exclude=$Matches[3] -eq 'Out'
        $users=@{}
        if ($exclude) {
            if ($risk) {
                # A scoped risk policy reaches the P2 charge, unlike a tenant-wide one.
                $Directory.Groups.risk.Members=@(1..10)
                $users.includeGroups=@($Directory.Groups.risk.Key)
            } else { $users.includeUsers=@('All') }
            if ($role) { $users.excludeRoles=@($Directory.Template) }
            else { $users.excludeGroups=@($Directory.Groups.credit.Key) }
        } elseif ($role) { $users.includeRoles=@($Directory.Template) }
        else { $users.includeGroups=@($Directory.Groups.credit.Key) }
        $conditions=@{users=$users}
        if ($risk) { $conditions.signInRiskLevels=@('high') }
        $Directory.Policies.Add(@{id=$Schedule; displayName=$Schedule;state='enabled';conditions=$conditions})
    }
}
