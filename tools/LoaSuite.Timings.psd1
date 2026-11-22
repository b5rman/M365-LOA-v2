# Seconds per test file, used by tools/Invoke-LoaSuite.ps1 to split the suite into shards of about
# equal length: files go longest first, each onto the shard with the least time so far.
#
# Measured on 2026-10-31 by Invoke-LoaSuite.ps1 -UpdateTimings: 82 test files in 3 shard(s),
# every check passed. Machine: 12 logical CPUs. Each value is the duration Pester reported for the file,
# in seconds, while the shards ran side by side, so it includes the slowdown from that.
# 2026-11-02: KioskAlreadyHeld.Tests.ps1 (the 83rd file, PR #392) added by hand from one passing three-shard run
# of the whole suite on this machine (5.21 s), so the split no longer estimates it from its size; no other value changed.
# 2026-11-03: LicenseGrace.Tests.ps1 (Lane D, the per-licence grace window) added by hand at 19.4 s, the median of five standalone runs of the
# file on this machine, not a shard run (13.9 s before its whole-catalogue Describe was added); no other value changed.
# 2026-11-22: GuestPhoneNetting.Tests.ps1 (the guest + Teams Phone netting, the follow-up to PR #419) added by hand at 11.7 s, the fastest of six standalone runs of the file on a
# machine shared with other sessions (11.7 s to 32.4 s, one process at a time); no other value changed.
# 2026-11-22: GuestPhoneNetting.Tests.ps1 re-measured at 17.2 s for 139 tests (the paired step and the generated Word proposal added), the fastest of five standalone runs on the same shared machine; no other value changed.
# 2026-11-22: RoomsWholeAccountReads.Tests.ps1 (the whole-account reads of scenarios 260, 025 and 080, the follow-up to PR #419) added by hand at 14.3 s, the median of
# five standalone runs of the file on this machine, not a shard run; no other value changed.
# 2026-11-22: RoomProviderSurvives.Tests.ps1 (the follow-up to PR #419, a provider used as cover must survive) added by hand at 15.4 s, the median of three
# standalone runs of the file on this machine, not a shard run; no other value changed.
#
# A file that is not listed is estimated from its size: EstimateSecondsPerKilobyte per KB (1024 bytes),
# never below MinimumSeconds; both are kept from the file this one replaces.
#
# Refresh it with: pwsh -NoProfile -File tools/Invoke-LoaSuite.ps1 -UpdateTimings (on an otherwise idle
# machine; it writes only after a run in which every check passed).
@{
    Version = 1
    EstimateSecondsPerKilobyte = 0.032
    MinimumSeconds = 1
    Seconds = @{
        'AppRegistrationSetup.Tests.ps1' = 27.6
        'ArchiveDataAtRisk.Tests.ps1' = 5.3
        'ArchiveDisplayBoundaries.Tests.ps1' = 5.2
        'ArchiveExchangeCapacity.Tests.ps1' = 6.6
        'ArchivePlanSwitchedOff.Tests.ps1' = 5.7
        'ArchiveSizeReading.Tests.ps1' = 4.5
        'ArchiveStorageWarnings.Tests.ps1' = 5.9
        'ArchiveWastePresentation.Tests.ps1' = 4.7
        'AssessmentDoc.Tests.ps1' = 5.0
        'AssessmentTextBudget.Tests.ps1' = 4.9
        'AuditLogCollection.Tests.ps1' = 32.4
        'AuditLogConfirmedFamilies.Tests.ps1' = 3.2
        'AuditLogCopilotIntensity.Tests.ps1' = 9.3
        'AuditLogHarness.Tests.ps1' = 4.0
        'AuditLogIdentityFix.Tests.ps1' = 6.8
        'AuditLogKeepSignals.Tests.ps1' = 23.6
        'CallingPlanSpellings.Tests.ps1' = 3.3
        'CardWordingRender.Tests.ps1' = 10.4
        'CatalogueLearnRows.Tests.ps1' = 4.0
        'CiChangeScope.Tests.ps1' = 6.8
        'Classes.Tests.ps1' = 2.7
        'ComplianceCollection.Tests.ps1' = 2.7
        'Connection.Tests.ps1' = 3.9
        'DocxBrand.Tests.ps1' = 7.2
        'DocxFinalize.Tests.ps1' = 3.5
        'DuplicatePerLicense.Tests.ps1' = 4.2
        'EffectiveSkuSetPerLicense.Tests.ps1' = 5.2
        'EntraCollection.Tests.ps1' = 5.3
        'ExcelWriter.Tests.ps1' = 48.6
        'ExchangeTargetPrices.Tests.ps1' = 4.1
        'ExoCollection.Tests.ps1' = 4.9
        'ForwardingReclaimStandDown.Tests.ps1' = 4.3
        'FrontlineComplianceArchive.Tests.ps1' = 4.2
        'FrontlineKioskArchive.Tests.ps1' = 3.6
        'GraphCollection.Tests.ps1' = 2.2
        'GuestArchiveReplacement.Tests.ps1' = 2.6
        'GuestDormancyStandDown.Tests.ps1' = 3.9
        'GuestLegacyStandDown.Tests.ps1' = 3.3
        'GuestPhoneNetting.Tests.ps1' = 17.2
        'GuideCoverage.Tests.ps1' = 4.1
        'HeatmapHtml.Tests.ps1' = 54.9
        'Helpers.Tests.ps1' = 12.7
        'HoldWaitingRemovalStandDown.Tests.ps1' = 6.7
        'InformationalBesideRoute.Tests.ps1' = 5.1
        'JsSuite.Tests.ps1' = 23.5
        'KioskAlreadyHeld.Tests.ps1' = 5.2
        'KioskClientWording.Tests.ps1' = 3.0
        'LicenseGrace.Tests.ps1' = 19.4
        'LoaSuite.Tests.ps1' = 19.7
        'NamesAndPrices.Tests.ps1' = 3.4
        'OrchestratorGuards.Tests.ps1' = 5.9
        'OutputWriter.Tests.ps1' = 3.6
        'PbiActivityCollection.Tests.ps1' = 5.4
        'PostProcessorLoggerState.Tests.ps1' = 6.2
        'PowerAppsReview.Tests.ps1' = 5.6
        'PowerAutomateCatalogue.Tests.ps1' = 4.0
        'PowerBiPlanSwitchedOff.Tests.ps1' = 3.4
        'PstnCollection.Tests.ps1' = 3.3
        'PurviewSuiteCoverage.Tests.ps1' = 3.2
        'RemediationDoc.Tests.ps1' = 3.0
        'RemediationEngine.Tests.ps1' = 6.4
        'RemediationPlanHtml.Tests.ps1' = 17.4
        'RepoLayout.Tests.ps1' = 19.7
        'RetainedArchiveAddOn.Tests.ps1' = 3.7
        'RetainedArchiveEntitlement.Tests.ps1' = 2.9
        'RoomsWholeAccountReads.Tests.ps1' = 14.3
        'RoomProviderSurvives.Tests.ps1' = 15.4
        'Scenario070Order.Tests.ps1' = 4.1
        'Scenario275Archive.Tests.ps1' = 3.3
        'ScenarioEngine.Tests.ps1' = 3.3
        'Scenarios.Tests.ps1' = 161.6
        'ScriptAnalysis.Tests.ps1' = 29.2
        'SeatSweep.Tests.ps1' = 215.9
        'SignInLogCollection.Tests.ps1' = 6.6
        'SkippedWarningsGuard.Tests.ps1' = 2.1
        'SkuFriendlyNamesRefresh.Tests.ps1' = 11.2
        'SkuInventory.Tests.ps1' = 4.6
        'SliceConsumerGuard.Tests.ps1' = 3.7
        'StubModules.Tests.ps1' = 2.2
        'SummaryEngine.Tests.ps1' = 13.6
        'SummaryXLS.Tests.ps1' = 55.6
        'TagDisplay.Tests.ps1' = 2.8
        'TargetLicense.Tests.ps1' = 5.0
        'TenantSpend.Tests.ps1' = 4.2
        'TrialReaders.Tests.ps1' = 3.1
        'UnassessedLicenceScenarios.Tests.ps1' = 29.5
        'UserContext.Tests.ps1' = 3.7
    }
}
