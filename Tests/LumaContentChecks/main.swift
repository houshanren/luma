import TestSupport

runSourceChecks()
runCatalogRoutingChecks()
await runTransportChecks()
await runPlaybackChecks()
await runCatalogPlaybackChecks()
runIPTVChecks()
runTitleNormalizerChecks()
runTMDBEnrichmentChecks()

CheckRecorder.shared.finish()
