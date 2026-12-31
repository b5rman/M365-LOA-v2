using module ../modules/Classes.psm1

# Narrow presentation fixtures. The historical inventory is a read-only pin.
# These inputs describe a pre-existing recommendation, never simulate detection.
BeforeDiscovery {
    $cases = @'
010;DISABLED_ACCOUNT_REVIEW;Sign-in blocked with a mailbox to preserve;retention|service
028;DEVICE_ACCOUNT;Device licenses assigned to a non-interactive account;device owner
070;DUPLICATE_NOTE;Two assignments may supply the same service;both|existing coverage
082;FRONTLINE_COMPLIANCE;Office activation without detected desktop rights;retir|deactivat
085;SUITE_INVERSION;E3 plus paid add-ons costs more than E5;E5
091;TEAMS_STANDALONE_SHELFWARE;No Teams meetings or chats measured;reassign.*calling|calling.*reassign
100;COPILOT;Copilot assignment without a workload breakdown;Copilot
100;COPILOT_PREREQUISITE;No qualifying Copilot base license identified;base license
100;AI_ADDON_OVERLAP;Copilot and Teams Premium both provide meeting recap;Teams Premium
100;AI_OVERLAP_REVIEW;Two meetings organized with Teams Premium assigned;webinar
100;COPILOT_SECURITY;Security Copilot with no productivity usage;security team
100;COPILOT_STUDIO;Studio license with agent ownership unmeasured;agent.*owner|owner.*agent
105;CALLING_PLAN_SHELFWARE;No calls recorded on the calling plan;number|routing
106;PSTN_RIGHTSIZE;International calling plan with domestic calls only;domestic
110;COMPLIANCE_GAP;Existing control without verified license coverage;control
110;PIM_COMPLIANCE;Privileged role eligibility with no PIM coverage;privileged
120;EXO_RIGHTSIZE;Exchange Online Plan 2 with a small mailbox;Plan 2.*Plan 1
125;GUEST_ROOM_REVIEW;Guest account linked to a room mailbox;room
140;DEFENDER_REVIEW;Separate Defender licenses with a potential suite option;equivalent protection
142;COMPLIANCE_COVERAGE;Mail protection assigned without verified retention coverage;retention
145;BIZ_BASIC_REVIEW;Desktop Office requirements are unresolved;desktop
150;CLOUD_PC;Cloud PC assigned with no workload breakdown;connection
150;CPC_PREREQUISITE;Cloud PC assigned without verified base rights;prerequisite
150;DATA_GAP;Cloud PC connection history unavailable;Cloud PC.*connection|connection.*Cloud PC
155;UNLICENSED_OD_DATA;Unlicensed account with three OneDrive files;3 OneDrive files
165;TEAMS_TRIAL_TRANSITION;Teams trial is the only Teams license;Teams
170;STORAGE_WARNING;Stored data needs protection before a plan change;storage|stored data
170;ONEDRIVE_STORAGE;OneDrive approaching storage limit;shared storage
170;ARCHIVE_STORAGE;Archive approaching capacity;expand|expansion
174;PBI_PPU_ACCESS_REVIEW;Pro assigned with activity in Premium Per User content;Premium Per User
175;PBI_REVIEW;Power BI access without verified workspace capacity;publishing.*workspace
176;PBI_VIEWER_FREE;Viewer only on qualifying capacity;Fabric.*qualifying
178;PBI_PPU_SHELFWARE;No Premium Per User activity in partial logs;incomplete.*refresh
178;PBI_PPU_UNRESOLVED;Premium workspace access could not be established;workspace
178;PBI_PPU_TO_PRO;Pro features sufficient for observed activity;Power BI Pro.*refresh
185;BUNDLE;Office 365 E3 with EMS E3 and Windows E3;Microsoft 365.*Windows|Windows.*Microsoft 365
190;ARBITRAGE;An alternative Business plan could fit;Business
190;E1_TO_BASIC;Office 365 E1 with eligible Business Basic services;E1.*Business Basic
190;E3_TO_BP;E3 workloads could move to Business Premium;Business Premium
190;APPS_ARBITRAGE;Enterprise app controls may be unnecessary;Apps for business
195;FRANKENSTEIN;Separate plans could fit into a suite;suite
195;FRANKENSTEIN_FRONTLINE;Frontline plus add-ons with services outside the suite;Frontline
195;BIZ_PREMIUM_INVERSION;Business Standard with security add-ons;Business Premium
195;FRANKENSTEIN_BUNDLE;Business Basic plus desktop apps;Business Standard
200;ENTRA_P2_DOWNGRADE;Incomplete governance records for an Entra ID P2 holder;Governance data is incomplete.*Entra ID P2
210;ARCHIVE_WASTE;Separate archive license with uncertain coverage;archiv
210;REDUNDANT_ARCHIVE;Separate Archiving add-on overlaps with retained rights;archiv.*retention
210;OVER_LICENSED_ARCHIVE;Separate Archiving with future preservation requirements unresolved;preservation
215;WINDOWS_WASTE;Windows rights may still support a Cloud PC;Cloud PC
220;VISIO_SEEDED;Basic web diagrams with a separate Visio plan;separate.*plan|standalone
225;INTUNE_SHELFWARE;No enrolled device in the completed device report;no enrolled devices.*app protection
226;INTUNE_DEVICE_NEVER_SYNCED;One enrolled device with no recorded sync;provisioning.*owner|owner.*provisioning
226;INTUNE_DEVICE_STALE;Device last synced more than 90 days ago;retired|retirement
227;INTUNE_ENROLLMENT_GAP;One enrolled device without identified management rights;Intune.*retirement.*management
230;DEFENDER_OVERLAP;A standalone Defender license overlaps suite protection;Defender.*protection
232;ENTRA_SUITE_OVERLAP;Entra Suite plus separate governance;governance
232;ENTRA_BUNDLE;Separate identity and governance licenses;Entra Suite
232;INTUNE_SUITE_OVERLAP;Mobile app management may still require Tunnel;Tunnel
240;PBI_PRO_WASTE;E5 alongside separate Power BI Pro;E5.*Power BI Pro|Power BI Pro.*E5
260;BIZ_PURVIEW_REVIEW;Purview controls still in planning;Purview
260;BIZ_PURVIEW_WASTE;No Purview controls in assessed workloads;Purview
270;STALE_ACTIVATION;Office installed but no desktop use observed;activation.*license
272;EXTERNAL_SHARING;One file shared with an external recipient;1 file was shared.*recipient
273;DUPLICATE_PERSON;Two licensed accounts with a matching display name;purpose.*workload|workload.*purpose
274;UNATTENDED_COHOLD;An automation account holds multiple plans;owner.*automation|automation.*owner
274;UNATTENDED_HUMAN_USE;Interactive activity alongside unattended processes;human access
278;BUNDLE_OPPORTUNITY;Separate mail and Office licenses eligible for consolidation;Business Standard
279;STANDALONE_APPS;Only web and mobile app activity measured;desktop
280;USAGE_OBSERVATION;An isolated workload usage pattern;no license change|alone
280;WEB_MOBILE_ONLY;Office apps used in a browser only;desktop.*offline
283;POWER_APPS_REVIEW;Model-driven app use was not measured;model-driven.*connector
285;PURVIEW_DLP_EXCLUDED;Scoped policies without a confirmed match;policy|policies
285;PURVIEW_DLP_OVERLAP;Data loss prevention workloads overlap E3;E3
285;PURVIEW_DLP_SCOPE;Data loss prevention coverage applies to the account;policy|policies
010;SHARED_MAILBOX_HOLD;Blocked shared mailbox with active hold;hold
020;SHARED_MAILBOX_HOLD;Shared mailbox under legal hold;hold
025;NON_HUMAN_PREMIUM;Premium suite on a resource with an archive;Plan 2.*archive
026;NON_HUMAN_ADDON;Add-on assigned to a resource used by delegates;delegates|applications
030;AUTOMATION_ACCOUNT;Background sign-in without interactive history;service owner|workload identity
030;SHARED_MBX_CANDIDATE;Mailbox receives messages without interactive history;delegate|conversion|shared mailbox
040;AUTOMATION_ACCOUNT;Old interactive sign-in with recent service activity;service owner|workload identity
040;SHARED_MBX_CANDIDATE;Long-idle account still receiving mail;delegate|conversion|shared mailbox
050;BACKGROUND_SYNC;Five files synced with no recent interactive use;sync
060;ADMIN_REVIEW;Administrator with productivity licenses;administrator|privileged
080;FRONTLINE_BLOCKED;Frontline move blocked by unread storage;storage
081;FRONTLINE_DOWNGRADE;OneDrive exceeds the proposed smaller storage limit;2 GB
090;TEAMS_UNBUNDLING;Suite includes Teams with no recorded activity;No Teams activity.*Consider an edition without Teams only if
095;INACTIVE_ADDON;Audio Conferencing usage unverified;dial-in
130;LEGACY_SERVICE;IMAP activity from a client application;IMAP.*protocol
135;FORWARDING_MAILBOX;Mail forwards to an external recipient;external
160;ROOM_EQUIPMENT;Equipment mailbox potentially linked to a room device;booking|Teams Rooms
177;PBI_UNLICENSED_CONSUMER;Four report events without workspace entitlement;workspace
180;E5_VOICE;Incomplete dial-in call log;dial-in
190;E3_TO_E1;Office 365 E3 with measured web use;Office 365 E1
205;EXO_KIOSK;Small mailbox using web access;Kiosk
235;OD_KIOSK_WASTE;Storage use unmeasured;unknown|unverified
245;SPO_PLAN_MISMATCH;SharePoint Plan 2 assigned with no usage measurement;SharePoint
250;AUDIO_CONF_SHELFWARE;No measured meeting dial-ins over 90 days;dial-in
255;E3_TO_E1;E3 with a measured mailbox below the E1 limit;Office 365 E1
256;EXO_ONLY_DOWNGRADE;Exchange-only option subject to storage requirements;Exchange
265;F3_TO_F1;F3 assigned with unresolved mailbox dependency;mailbox
271;NEVER_ACTIVATED;Desktop applications never activated;desktop|activation
275;EXO_SHELFWARE;Mailbox shows no recent traffic;forwarding|delegate|retention
281;OVERLAPPING;Group and direct assignment of the same product;group
'@ | ConvertFrom-Csv -Delimiter ';' -Header Producer,Tag,Observation,Decision
    $samples = foreach ($case in $cases) {
        @{ Producer=$case.Producer; Tag=$case.Tag; Observation=$case.Observation; Decision=$case.Decision }
    }
}

Describe 'Advisory family decisions' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -DisableNameChecking -Force
        $pin = Get-Content "$PSScriptRoot/fixtures/AdvisoryDecisions.json" -Raw | ConvertFrom-Json -AsHashtable
    }
    It 'keeps the paid Business Basic option separate from a supporting Premium alternative' {
        # The 145/195 fork leaves the second card at zero when Basic already claims the seat.
        $ctx = [UserContext]@{IsLicensed=$true; IsAccountEnabled=$true; WebApps='Word'}
        $basic = [Recommendation]@{
            Tag='BIZ_DOWNGRADE'; Text='Business Basic could cover web use.'
            Priority=145; Tier=2; Confidence='Medium'; Savings=48d
        }
        $premium = [Recommendation]@{
            Tag='BIZ_PREMIUM_INVERSION'; Text='Business Premium could replace the separate plans.'
            Priority=195; Tier=2; Confidence='Review'; Savings=0d
        }
        $cards = @($basic,$premium)
        $raw = $cards | ConvertTo-Json -Depth 10
        $row = [pscustomobject]@{
            Assessment=($cards.Text -join ' | '); 'All Tags'='BIZ_DOWNGRADE; BIZ_PREMIUM_INVERSION'
            'Estimated Annual Savings (EUR)'=48d; 'Estimated Compliance Cost (EUR)'=0d
            'Assessment Confidence'='Medium'
        }
        $view = New-LoaAssessmentPresentation $ctx $cards $row D90 @{}
        $view.Status | Should -BeExactly Reviewed
        $view.Summary | Should -Match 'Business Basic and Business Premium are alternatives\. Their savings cannot be combined\.'
        $view.Summary | Should -Match 'A supporting finding needs review\.'
        $view.Summary | Should -Match '48\.00 annual estimate applies to the Business Basic option'
        $view.Details -split ' \| ' | Should -BeExactly @($basic.Text,"For review $([char]0x2014) $($premium.Text)")
        ($cards | ConvertTo-Json -Depth 10) | Should -BeExactly $raw
        $row.'Estimated Annual Savings (EUR)' | Should -Be 48d
    }

    It 'covers every label outside the grid and original examples' -ForEach @(@{Labels=@($cases.Tag)}) {
        @($Labels | Sort-Object -Unique | Where-Object { $_ -in $pin.OutsideRichSets }) -join ',' |
            Should -BeExactly (@($pin.OutsideRichSets | Sort-Object) -join ',')
    }

    It 'exercises each producer and every source of shared labels' -ForEach @(@{Cases=$cases}) {
        $pin.Producers.Count | Should -Be 72
        foreach ($name in $pin.Producers.Keys) {
            $id = $name.Substring(0,3)
            $source = @($Cases | Where-Object Producer -eq $id)
            $source.Count | Should -BeGreaterThan 0 -Because $name
            foreach ($shared in 'SHARED_MAILBOX_HOLD','AUTOMATION_ACCOUNT','SHARED_MBX_CANDIDATE','E3_TO_E1') {
                if ($shared -in $pin.Producers[$name].Tags) { $source.Tag | Should -Contain $shared -Because $name }
            }
        }
    }

    It '<Producer> <Tag> preserves the evidence and identifies the customer decision' -ForEach $samples {
        $key = @($pin.Producers.Keys -like "$Producer-*")
        $key.Count | Should -Be 1
        $pin.Producers[$key[0]].Tags | Should -Contain $Tag
        $pin.Producers[$key[0]].Decision | Should -Not -BeNullOrEmpty
        $context = [UserContext]@{
            IsLicensed=$true; IsAccountEnabled=$true
        }
        $facts = @{}
        $evidence = @{ Devices=$true; Pim=$true; Apps=$true }
        switch ($Tag) {
            'SHARED_MAILBOX_HOLD' { $context.IsSharedMailbox=$true; $context.IsLitigationHold=$true }
            'AUTOMATION_ACCOUNT' { $context.NiEvidence='A background sign-in was recorded yesterday.' }
            'SHARED_MBX_CANDIDATE' { $context.EmailReceive=64; $context.MailboxSizeMB=128 }
            'BACKGROUND_SYNC' { $context.ODSynced=5 }
            'ADMIN_REVIEW' { $context.IsAdmin=$true }
            'FRONTLINE_BLOCKED' { $facts.BlockReason='Storage' }
            'FRONTLINE_DOWNGRADE' { $context.ODStorageMB=4096 }
            'INACTIVE_ADDON' { $facts.Product='Audio Conferencing'; $facts.Measured=$false }
            'LEGACY_SERVICE' { $context.EmailClientsStr='IMAP' }
            'FORWARDING_MAILBOX' { $context.ForwardingIsExternal=$true }
            'PBI_UNLICENSED_CONSUMER' { $context.PbiEventCount=4 }
            'E5_VOICE' { $facts.Proxy=$true }
            'AUDIO_CONF_SHELFWARE' { $facts.Days=90 }
            'E3_TO_E1' { $context.MailboxSizeMB=2500; $context.WebApps='Word' }
            'EXO_KIOSK' { $context.MailboxSizeMB=512 }
            'EXTERNAL_SHARING' { $context.OneDrive=@{'Shared Externally File Count'=1} }
            'UNLICENSED_OD_DATA' { $context.IsLicensed=$false; $context.ODFileCount=3 }
            'DISABLED_ACCOUNT_REVIEW' { $context.IsAccountEnabled=$false; $context.MailboxSizeMB=1400 }
            'EXO_RIGHTSIZE' { $context.MailboxSizeMB=1200 }
            'ARCHIVE_STORAGE' { $context.ArchiveSizeMB=98000; $context.HasArchiveMailbox=$true }
            'ONEDRIVE_STORAGE' { $context.ODStorageMB=984000 }
            'AI_OVERLAP_REVIEW' { $context.TeamsMeetingsOrganized=2 }
            'ENTRA_P2_DOWNGRADE' { $facts.Governance='Unknown' }
            'PBI_PPU_SHELFWARE' { $facts.Complete=$false }
            'STALE_ACTIVATION' { $context.ActivatedPlatforms='Windows' }
            { $_ -in 'INTUNE_DEVICE_NEVER_SYNCED','INTUNE_DEVICE_STALE','INTUNE_ENROLLMENT_GAP' } { $context.ManagedDeviceCount=1 }
        }
        $rec = [Recommendation]@{
            Tag=$Tag; Text="$Observation."; Confidence='Review'; Tier=2; Priority=[int]$Producer
            Metadata=@{Presentation=$facts}
        }
        $row = [pscustomobject]@{
            Assessment=$rec.Text; 'All Tags'=$Tag
            'Estimated Annual Savings (EUR)'=0d; 'Estimated Compliance Cost (EUR)'=0d
        }
        $result = Get-LoaFindingText $context $rec 0 $row D90 $evidence
        $result.Supported | Should -BeTrue
        $result.Summary | Should -Match $Decision
        $result.Evidence | Should -BeExactly "$Observation."
        $result.Tag | Should -BeExactly $Tag
        $result.Savings | Should -Be 0
        $result.MoneyKind | Should -BeExactly None
        $rec.Confidence | Should -BeExactly Review
    }
}


Describe 'Registration defaults with only retagged outputs' {
    BeforeAll {
        . "$PSScriptRoot/ConsultantReview/Inventory.ps1"
        $inventory = Get-Content "$PSScriptRoot/ConsultantReview/ReasonInventory.json" -Raw | ConvertFrom-Json -AsHashtable
    }
    # The conservative summaries above exercise a renderer fallback for these seven.
    # Trace the actual constructor-to-add paths independently of the fallback examples.
    It '<Producer> replaces its default on all <Outputs> output paths' -ForEach @(
        @{Producer='100';Outputs=8}
        @{Producer='110';Outputs=7}
        @{Producer='150';Outputs=7}
        @{Producer='190';Outputs=5}
        @{Producer='195';Outputs=4}
        @{Producer='210';Outputs=2}
        @{Producer='280';Outputs=4}
    ) {
        $name = ($inventory.Producers.Keys -like "$Producer-*")[0]
        $path = Join-Path "$PSScriptRoot/../scenarios" $name
        $ast = Read-ReviewAst $path
        $outputsFound = @($ast.FindAll({param($node)
            $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
                $node.Extent.Text -eq '$results.Add($rec)'
        },$true))
        $outputsFound.Count | Should -Be $Outputs
        foreach ($call in $outputsFound) {
            $block = $call.Parent
            while ($block -and !$block.Statements) { $block = $block.Parent }
            $before = @($block.Statements | Where-Object { $_.Extent.EndOffset -le $call.Extent.StartOffset })
            $ctor = @($before | Where-Object { $_.Extent.Text -match '^\$rec\s*=\s*\[Recommendation\]::new\(\)' })[-1]
            $ctor | Should -Not -BeNullOrEmpty
            $pathStatements = @($before | Where-Object { $_.Extent.StartOffset -gt $ctor.Extent.EndOffset })
            $writes = @($pathStatements | Where-Object { $_.Extent.Text -match '^\$rec\.Tag\s*=' })
            if (!$writes.Count -and $Producer -eq '150') {
                # The last Cloud PC fallback sets a tag in both the if and the else.
                $choice = @($pathStatements | Where-Object {
                    $_ -is [Management.Automation.Language.IfStatementAst] -and $_.ElseClause -and $_.Extent.Text -match '\$rec\.Tag\s*='
                })
                $choice.Count | Should -Be 1
                $writes = foreach ($arm in @($choice[0].Clauses.Item2) + $choice[0].ElseClause) {
                    $assigned = @($arm.Statements | Where-Object { $_.Extent.Text -match '^\$rec\.Tag\s*=' })
                    $assigned.Count | Should -Be 1
                    $assigned[0]
                }
            }
            @($writes).Count | Should -BeGreaterThan 0
            foreach ($write in $writes) {
                foreach ($tag in Get-ReviewLiteralTag $write.Right) {
                    $tag | Should -Not -BeExactly $inventory.Producers[$name].Default
                    $inventory.Producers[$name].Assignments | Should -Contain $tag
                }
            }
        }
    }
}

Describe 'Service decisions at evidence and amount boundaries' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -DisableNameChecking -Force
    }
    It '<Tag> with <Reason> keeps the supported action and the existing value' -ForEach @(
        @{Tag='STALE_ACTIVATION';Reason='unavailable usage report';Value=0;Expected='usage is unverified';Forbidden='No app use was recorded'}
        @{Tag='STALE_ACTIVATION';Reason='measured inactivity';Value=0;Expected='No app use was recorded in 90 days';Forbidden='reassign'}
        @{Tag='DEVICE_ACCOUNT';Reason='unread enrollment';Value=0;Expected='could not verify Intune enrollment';Forbidden='no enrolled device'}
        @{Tag='DEVICE_ACCOUNT';Reason='one managed device';Value=0;Expected='retain.*device';Forbidden='no enrolled device'}
        @{Tag='EXTERNAL_SHARING';Reason='multiple shared files';Value=0;Expected='3 files were shared';Forbidden='1 file was shared'}
        @{Tag='EXO_RIGHTSIZE';Reason='retained archive add-on';Value=72;Expected='Plan 1.*retaining Exchange Online Archiving';Forbidden='releasing'}
        @{Tag='EXO_RIGHTSIZE';Reason='unknown storage';Value=0;Expected='retaining Exchange Online Plan 2';Forbidden='replacing'}
        @{Tag='BIZ_PURVIEW_WASTE';Reason='unmeasured protection';Value=0;Expected='retain.*Purview';Forbidden='found no configured'}
        @{Tag='BIZ_PURVIEW_WASTE';Reason='measured protection';Value=120;Expected='reassign.*Purview';Forbidden='unavailable'}
        @{Tag='BUNDLE_OPPORTUNITY';Reason='privileged access';Value=0;Expected='no consolidation savings';Forbidden='reassign|release'}
        @{Tag='BUNDLE_OPPORTUNITY';Reason='eligible consolidation';Value=90;Expected='Business Standard.*mail';Forbidden='no consolidation savings'}
    ) {
        $context = [UserContext]@{IsLicensed=$true; IsAccountEnabled=$true}
        $rec = [Recommendation]@{Tag=$Tag; Tier=2; Text="$Reason."; Savings=$Value; Confidence='Review'}
        $evidence = @{Apps=$false; Devices=$true}
        switch ($Reason) {
            'measured inactivity' { $evidence.Apps=$true }
            'unread enrollment' { $evidence.Devices=$false }
            'one managed device' { $context.ManagedDeviceCount=1 }
            'multiple shared files' {
                $context.OneDrive=@{'Shared Externally File Count'=2}
                $context.SharePoint=@{'Shared Externally File Count'=1}
            }
            'retained archive add-on' {
                $context.HasArchiveMailbox=$true; $context.MailboxSizeMB=1200
                $rec.Metadata.ArchiveCapacityBasis='RetainedEoa'
            }
            'privileged access' { $context.IsAdmin=$true }
        }
        $row = [pscustomobject]@{Assessment=$rec.Text; 'All Tags'=$Tag; 'Estimated Annual Savings (EUR)'=$Value}
        $result = Get-LoaFindingText $context $rec 0 $row D90 $evidence
        $result.Summary | Should -Match $Expected
        $result.Summary | Should -Not -Match $Forbidden
        $result.Savings | Should -Be $Value
        $result.MoneyKind | Should -BeExactly $(if ($Value -gt 0) { 'Candidate' } else { 'None' })
        $rec.Text | Should -BeExactly "$Reason."
    }
}
