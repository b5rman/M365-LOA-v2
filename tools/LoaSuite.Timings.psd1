# Seconds per test file, used by tools/Invoke-LoaSuite.ps1 to split the suite into shards of about
# equal length: files go longest first, each onto the shard with the least time so far.
#
# Measured on 2026-10-10 by Invoke-LoaSuite.ps1 -UpdateTimings: 64 test files in 3 shard(s),
# every check passed. Machine: 6 logical CPUs. Each value is the duration Pester reported for the file,
# in seconds, while the shards ran side by side, so it includes the slowdown from that.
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
        'AppRegistrationSetup.Tests.ps1' = 36.9
        'ArchiveDataAtRisk.Tests.ps1' = 5.3
        'ArchiveDisplayBoundaries.Tests.ps1' = 10.7
        'ArchiveExchangeCapacity.Tests.ps1' = 7.9
        'ArchivePlanSwitchedOff.Tests.ps1' = 7.1
        'ArchiveSizeReading.Tests.ps1' = 1.6
        'ArchiveStorageWarnings.Tests.ps1' = 5.3
        'ArchiveWastePresentation.Tests.ps1' = 2.6
        'AssessmentDoc.Tests.ps1' = 3.9
        'AssessmentTextBudget.Tests.ps1' = 5.1
        'CatalogueLearnRows.Tests.ps1' = 3.8
        'CiChangeScope.Tests.ps1' = 4.8
        'Classes.Tests.ps1' = 1.6
        'ComplianceCollection.Tests.ps1' = 2.1
        'Connection.Tests.ps1' = 1.9
        'DocxBrand.Tests.ps1' = 4.4
        'DocxFinalize.Tests.ps1' = 2.0
        'DuplicatePerLicense.Tests.ps1' = 5.1
        'EffectiveSkuSetPerLicense.Tests.ps1' = 4.3
        'EntraCollection.Tests.ps1' = 1.6
        'ExcelWriter.Tests.ps1' = 31.4
        'ExchangeTargetPrices.Tests.ps1' = 2.4
        'ExoCollection.Tests.ps1' = 2.8
        'ForwardingReclaimStandDown.Tests.ps1' = 2.8
        'FrontlineComplianceArchive.Tests.ps1' = 2.4
        'FrontlineKioskArchive.Tests.ps1' = 2.6
        'GraphCollection.Tests.ps1' = 1.8
        'GuestArchiveReplacement.Tests.ps1' = 1.6
        'GuestDormancyStandDown.Tests.ps1' = 2.5
        'GuestLegacyStandDown.Tests.ps1' = 2.2
        'GuideCoverage.Tests.ps1' = 2.9
        'HeatmapHtml.Tests.ps1' = 25.6
        'Helpers.Tests.ps1' = 10.0
        'HoldWaitingRemovalStandDown.Tests.ps1' = 6.2
        'InformationalBesideRoute.Tests.ps1' = 4.1
        'JsSuite.Tests.ps1' = 32.7
        'KioskClientWording.Tests.ps1' = 3.6
        'LoaSuite.Tests.ps1' = 12.0
        'OrchestratorGuards.Tests.ps1' = 4.1
        'OutputWriter.Tests.ps1' = 2.2
        'PbiActivityCollection.Tests.ps1' = 4.3
        'PostProcessorLoggerState.Tests.ps1' = 5.3
        'PowerBiPlanSwitchedOff.Tests.ps1' = 2.6
        'PstnCollection.Tests.ps1' = 2.3
        'RemediationDoc.Tests.ps1' = 2.5
        'RemediationEngine.Tests.ps1' = 4.5
        'RemediationPlanHtml.Tests.ps1' = 17.9
        'RetainedArchiveAddOn.Tests.ps1' = 3.0
        'RetainedArchiveEntitlement.Tests.ps1' = 1.7
        'Scenario070Order.Tests.ps1' = 5.5
        'Scenario275Archive.Tests.ps1' = 2.1
        'ScenarioEngine.Tests.ps1' = 2.1
        'Scenarios.Tests.ps1' = 139.1
        'ScriptAnalysis.Tests.ps1' = 28.1
        'SeatSweep.Tests.ps1' = 136.4
        'SignInLogCollection.Tests.ps1' = 4.9
        'SkippedWarningsGuard.Tests.ps1' = 1.6
        'SkuFriendlyNamesRefresh.Tests.ps1' = 13.8
        'SkuInventory.Tests.ps1' = 3.8
        'SliceConsumerGuard.Tests.ps1' = 2.3
        'StubModules.Tests.ps1' = 3.7
        'SummaryEngine.Tests.ps1' = 6.1
        'SummaryXLS.Tests.ps1' = 24.8
        'TagDisplay.Tests.ps1' = 2.1
        'TargetLicense.Tests.ps1' = 4.8
        'UserContext.Tests.ps1' = 2.7
    }
}
