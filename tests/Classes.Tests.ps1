# Classes.Tests.ps1 — Pester tests for Classes.psm1
using module ..\modules\Classes.psm1

Describe 'Recommendation class' {
    It 'Creates with default values' {
        $rec = [Recommendation]::new()
        $rec.Tag        | Should -BeNullOrEmpty
        $rec.Category   | Should -BeNullOrEmpty
        $rec.Text       | Should -BeNullOrEmpty
        $rec.Savings    | Should -Be 0
        $rec.ComplianceCost | Should -Be 0
        $rec.Confidence | Should -BeNullOrEmpty
        $rec.Tier       | Should -Be 0
        $rec.Priority   | Should -Be 0
    }

    It 'Accepts all property assignments' {
        $rec = [Recommendation]::new()
        $rec.Tag        = 'DORMANT'
        $rec.Category   = 'Dormant'
        $rec.Text       = 'Test recommendation'
        $rec.Savings    = 1200.50
        $rec.ComplianceCost = 50.00
        $rec.Confidence = 'High'
        $rec.Tier       = 1
        $rec.Priority   = 40

        $rec.Tag        | Should -Be 'DORMANT'
        $rec.Savings    | Should -Be 1200.50
        $rec.Tier       | Should -Be 1
        $rec.Priority   | Should -Be 40
    }
}

Describe 'UserContext class' {
    It 'Creates with default property values' {
        $ctx = [UserContext]::new()
        $ctx.UPN            | Should -BeNullOrEmpty
        $ctx.IsLicensed     | Should -BeFalse
        $ctx.IsAdmin        | Should -BeFalse
        $ctx.IsGuest        | Should -BeFalse
        $ctx.IsSharedMailbox | Should -BeFalse
        $ctx.HasAnyActivity | Should -BeFalse
        $ctx.IsDormant      | Should -BeFalse
        $ctx.MonthlyCost    | Should -Be 0
        $ctx.AnnualCost     | Should -Be 0
        $ctx.EmailTotal     | Should -Be 0
        $ctx.TeamsTotal     | Should -Be 0
        $ctx.ODTotal        | Should -Be 0
        $ctx.SPTotal        | Should -Be 0
        $ctx.HasOverlap     | Should -BeFalse
        $ctx.SignInDataLoaded | Should -BeFalse
        $ctx.NiSignatureVerdict | Should -Be ''
        $ctx.NiEvidence     | Should -Be ''
        # Defaults to 'Unknown', never 'None'/'OnPremises': a directly-constructed context
        # (every fixture predating the recipient sweep) must not accidentally satisfy the
        # on-premises hold suppression, which would silently drop a safety disclosure.
        $ctx.MailboxLocation | Should -Be 'Unknown'
        # 2026-09-07: a context nobody classified is NOT a B2B-invited guest (the internal
        # reading keeps 125-GuestReview's replacement mailbox leg priced), and its raw
        # external state is '' rather than $null so the CSV never prints a null.
        $ctx.IsB2BInvitedGuest | Should -BeFalse
        $ctx.ExternalUserState | Should -BeExactly ''
        $ctx.PSObject.Properties.Name | Should -Contain 'ArchiveSizeMB'
        $ctx.ArchiveSizeMB | Should -BeNullOrEmpty
    }

    It 'Has EffectiveSkuSet typed as HashSet[string]' {
        $ctx = [UserContext]::new()
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.EffectiveSkuSet.Add('EXCHANGESTANDARD') | Should -BeTrue
        $ctx.EffectiveSkuSet.Contains('exchangestandard') | Should -BeTrue
    }

    It 'Allows setting DaysSinceSignIn as int or empty string' {
        $ctx = [UserContext]::new()
        $ctx.DaysSinceSignIn = 42
        $ctx.DaysSinceSignIn | Should -Be 42
        $ctx.DaysSinceSignIn = ''
        $ctx.DaysSinceSignIn | Should -Be ''
    }

    It 'Allows Capabilities hashtable' {
        $ctx = [UserContext]::new()
        $ctx.Capabilities = @{ DefenderForO365 = $true; EntraIdTier = 'P2' }
        $ctx.Capabilities.DefenderForO365 | Should -BeTrue
        $ctx.Capabilities.EntraIdTier     | Should -Be 'P2'
    }

    It 'Carries measured archive sizes as decimals, including zero' {
        $ctx = [UserContext]::new()
        $ctx.ArchiveSizeMB = [decimal]0
        $ctx.ArchiveSizeMB | Should -BeOfType ([decimal])
        $ctx.ArchiveSizeMB | Should -Be ([decimal]0)

        $ctx.ArchiveSizeMB = [decimal]12.5
        $ctx.ArchiveSizeMB | Should -Be ([decimal]12.5)
    }
}
