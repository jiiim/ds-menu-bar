// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import XCTest

@testable import dsmenubar

/// Tests for `ServerConfiguration.Config`'s `Codable` behavior — in
/// particular the lenient custom decoder, whose whole point is that a saved
/// blob missing a key (an older build, or a field added by a future build)
/// falls back to that field's default instead of discarding the entire
/// saved configuration.
final class ServerConfigurationTests: XCTestCase {

    func testPerformanceDisplayPreferencePersistsOutsideServerConfig() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = ServerConfiguration(defaults: defaults)
        let serverConfig = configuration.snapshot()
        XCTAssertFalse(configuration.showsPerformanceInMenuBar)

        configuration.setShowsPerformanceInMenuBar(true)

        XCTAssertTrue(configuration.showsPerformanceInMenuBar)
        XCTAssertEqual(configuration.snapshot(), serverConfig)
        XCTAssertTrue(ServerConfiguration(defaults: defaults).showsPerformanceInMenuBar)
    }

    func testKeepAwakePreferencePersistsOutsideServerConfig() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = ServerConfiguration(defaults: defaults)
        let serverConfig = configuration.snapshot()
        XCTAssertFalse(configuration.keepsAwakeWhileRunning)

        configuration.setKeepsAwakeWhileRunning(true)

        XCTAssertTrue(configuration.keepsAwakeWhileRunning)
        XCTAssertEqual(configuration.snapshot(), serverConfig)
        XCTAssertTrue(ServerConfiguration(defaults: defaults).keepsAwakeWhileRunning)
    }

    func testQuitConfirmationPreferenceDefaultsOn() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(ServerConfiguration(defaults: defaults).confirmQuitWhileServerActive)
    }

    func testQuitConfirmationPreferencePersistsOutsideServerConfig() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = ServerConfiguration(defaults: defaults)
        let serverConfig = configuration.snapshot()
        XCTAssertTrue(configuration.confirmQuitWhileServerActive)

        configuration.setConfirmQuitWhileServerActive(false)

        XCTAssertFalse(configuration.confirmQuitWhileServerActive)
        XCTAssertEqual(configuration.snapshot(), serverConfig)
        XCTAssertFalse(ServerConfiguration(defaults: defaults).confirmQuitWhileServerActive)
    }

    func testQuitConfirmationDefaultsOnForASuiteWithOnlyUnrelatedKeys() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // A suite written by an earlier build holds other app preferences but
        // predates this key; the registration domain must still supply true.
        defaults.set(true, forKey: "dsmenubar.keepAwakeWhileServerRuns")

        XCTAssertTrue(ServerConfiguration(defaults: defaults).confirmQuitWhileServerActive)
    }

    func testAutoRestartPreferenceDefaultsOn() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(ServerConfiguration(defaults: defaults).autoRestartServer)
    }

    func testAutoRestartPreferencePersistsOutsideServerConfig() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = ServerConfiguration(defaults: defaults)
        let serverConfig = configuration.snapshot()
        XCTAssertTrue(configuration.autoRestartServer)

        configuration.setAutoRestartServer(false)

        XCTAssertFalse(configuration.autoRestartServer)
        XCTAssertEqual(configuration.snapshot(), serverConfig)
        XCTAssertFalse(ServerConfiguration(defaults: defaults).autoRestartServer)
    }

    func testAutoRestartDefaultsOnForASuiteWithOnlyUnrelatedKeys() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "dsmenubar.keepAwakeWhileServerRuns")

        XCTAssertTrue(ServerConfiguration(defaults: defaults).autoRestartServer)
    }

    func testQuitConfirmationDefaultDoesNotPolluteTheRegistrationDomain() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        let otherSuiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName),
              let other = UserDefaults(suiteName: otherSuiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            other.removePersistentDomain(forName: otherSuiteName)
        }

        // Default-on must be read from this suite, not registered: a
        // registration is process-wide and would leak into `other`.
        XCTAssertTrue(ServerConfiguration(defaults: defaults).confirmQuitWhileServerActive)
        XCTAssertNil(other.object(forKey: "dsmenubar.confirmQuitWhileServerActive"))
    }

    func testInitialSetupIsPromptedOnlyBeforeItIsCompleted() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = ServerConfiguration(defaults: defaults)
        XCTAssertTrue(configuration.needsInitialSetup)
        XCTAssertEqual(configuration.snapshot().serverPath, "")

        configuration.completeInitialSetup(serverPath: "", modelPath: "")
        XCTAssertTrue(configuration.needsInitialSetup)

        configuration.completeInitialSetup(
            serverPath: "~/custom/ds4-server",
            modelPath: "~/models/custom.gguf"
        )

        XCTAssertFalse(configuration.needsInitialSetup)
        XCTAssertEqual(
            configuration.snapshot().serverPath,
            DS4ServerCommand.expandingTilde("~/custom/ds4-server")
        )
        XCTAssertEqual(
            configuration.snapshot().modelPath,
            DS4ServerCommand.expandingTilde("~/models/custom.gguf")
        )
        XCTAssertEqual(
            ServerConfiguration(defaults: defaults).snapshot().serverPath,
            DS4ServerCommand.expandingTilde("~/custom/ds4-server")
        )
    }

    // MARK: - Round trip

    func testRoundTripPreservesCustomValues() throws {
        let original = ServerConfiguration.Config(
            serverPath: "~/custom/ds4-server",
            modelPath: "~/custom/model.gguf",
            host: "0.0.0.0",
            port: 9001,
            ctxSize: 2_000_000,
            kvDiskDir: "/var/tmp/kv",
            kvDiskSpaceMB: 65_536,
            kvCacheContinuedIntervalTokens: 12_500,
            mtpPath: "custom-mtp.gguf",
            qwenMTPDepth: .twoDrafts,
            qwenYarnFactor: .four,
            qwenImageMaxTokens: 8_192,
            mtpDraft: 8,
            mtpMode: .external,
            traceEnabled: false,
            tracePath: "~/custom-trace.jsonl",
            logPath: "~/custom.log",
            logMaxSizeMB: 250,
            launchAtLogin: true
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)

        XCTAssertEqual(decoded, original)
    }

    func testLegacyTracePathMigratesToSeparateEnabledState() throws {
        let enabled = try JSONDecoder().decode(
            ServerConfiguration.Config.self,
            from: Data(#"{"tracePath":"~/legacy-trace.jsonl"}"#.utf8)
        )
        XCTAssertTrue(enabled.traceEnabled)
        XCTAssertEqual(enabled.tracePath, "~/legacy-trace.jsonl")

        let disabled = try JSONDecoder().decode(
            ServerConfiguration.Config.self,
            from: Data(#"{"tracePath":""}"#.utf8)
        )
        XCTAssertFalse(disabled.traceEnabled)
        XCTAssertEqual(disabled.tracePath, ServerConfiguration.Config().tracePath)
    }

    // MARK: - Lenient decode of missing keys

    func testEmptyBlobDecodesToDefaults() throws {
        let data = "{}".data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)

        XCTAssertEqual(decoded, ServerConfiguration.Config())
    }

    func testMissingKeysFallBackToDefaultsIndividually() throws {
        // Only these two keys present; everything else must fall back to its
        // default rather than the decode failing outright.
        let json: [String: Any] = [
            "port": 9999,
            "mtpEnabled": true,
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)

        let defaults = ServerConfiguration.Config()
        XCTAssertEqual(decoded.port, 9999)
        XCTAssertEqual(decoded.mtpEnabled, true)
        // Everything else: unaffected by the partial blob.
        XCTAssertEqual(decoded.serverPath, defaults.serverPath)
        XCTAssertEqual(decoded.modelPath, defaults.modelPath)
        XCTAssertEqual(decoded.host, defaults.host)
        XCTAssertEqual(decoded.ctxSize, defaults.ctxSize)
        XCTAssertEqual(decoded.kvDiskDir, defaults.kvDiskDir)
        XCTAssertEqual(decoded.kvDiskSpaceMB, defaults.kvDiskSpaceMB)
        XCTAssertEqual(decoded.kvCacheContinuedIntervalTokens, defaults.kvCacheContinuedIntervalTokens)
        XCTAssertEqual(decoded.mtpPath, defaults.mtpPath)
        XCTAssertEqual(decoded.mtpDraft, defaults.mtpDraft)
        XCTAssertEqual(decoded.qwenMTPDepth, defaults.qwenMTPDepth)
        XCTAssertEqual(decoded.qwenYarnFactor, defaults.qwenYarnFactor)
        XCTAssertEqual(decoded.qwenImageMaxTokens, defaults.qwenImageMaxTokens)
        XCTAssertEqual(decoded.traceEnabled, defaults.traceEnabled)
        XCTAssertEqual(decoded.tracePath, defaults.tracePath)
        XCTAssertEqual(decoded.logPath, defaults.logPath)
        XCTAssertEqual(decoded.logMaxSizeMB, defaults.logMaxSizeMB)
        XCTAssertEqual(decoded.launchAtLogin, defaults.launchAtLogin)
    }

    func testUnknownKeysAreIgnoredNotFatal() throws {
        let json: [String: Any] = [
            "port": 1234,
            "someFieldFromAFutureBuild": "whatever",
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)

        XCTAssertEqual(decoded.port, 1234)
    }

    func testModelProfilesRoundTripAndLegacyMTPMigration() throws {
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        config.mtpMode = .external
        config.mtpDraft = 8
        config.modelProfiles[ServerConfiguration.Config.modelKey(
            for: config.modelPath,
            serverPath: config.serverPath
        )] = DS4TuningProfile(configuration: config)

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)
        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.modelProfiles.count, 1)

        let legacy = "{\"mtpEnabled\":true}".data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(ServerConfiguration.Config.self, from: legacy).mtpMode, .external)
    }

    func testLoadingCopiesALinkProfileToTheResolvedKey() throws {
        let suiteName = "dsmenubar-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-load-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = directory.appendingPathComponent("model.gguf")
        try Data().write(to: model)
        let link = directory.appendingPathComponent("current.gguf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: model)
        let realModel = ServerConfiguration.Config.modelKey(
            for: model.path,
            serverPath: ""
        )
        XCTAssertNotEqual(realModel, link.path)

        var saved = DS4TuningProfile()
        saved.ctxSize = 222_222
        var stored = ServerConfiguration.Config(modelPath: "/models/other.gguf")
        stored.modelProfiles[link.path] = saved
        defaults.set(try JSONEncoder().encode(stored), forKey: "dsmenubar.config")

        let loaded = ServerConfiguration(defaults: defaults).snapshot()

        XCTAssertEqual(loaded.modelProfiles[realModel], saved)
        XCTAssertEqual(loaded.modelProfiles[link.path], saved)
    }

    func testExistingVisionPathMigratesToEnabled() throws {
        let legacy = "{\"visionPath\":\"/tmp/vision.gguf\"}".data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: legacy)

        XCTAssertEqual(decoded.visionPath, "/tmp/vision.gguf")
        XCTAssertTrue(decoded.visionEnabled)
    }

    func testQwenEnvironmentSettingsRoundTripInModelProfile() throws {
        var config = ServerConfiguration.Config(modelPath: "/tmp/qwen.gguf")
        config.qwenMTPDepth = .oneDraft
        config.qwenYarnFactor = .two
        config.qwenImageMaxTokens = 2_048
        config = config.storingCurrentModelProfile()

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)
        XCTAssertEqual(decoded, config)

        let restored = decoded.selectingModel(
            path: "/tmp/qwen.gguf",
            profile: .from(architecture: "qwen4exp")
        )
        XCTAssertEqual(restored.qwenMTPDepth, .oneDraft)
        XCTAssertEqual(restored.qwenYarnFactor, .two)
        XCTAssertEqual(restored.qwenImageMaxTokens, 2_048)
    }

    func testDSparkConfidenceRoundTripsAutomaticAndCustom() throws {
        var automatic = ServerConfiguration.Config()
        automatic.dsparkConfidence = nil
        let automaticData = try JSONEncoder().encode(automatic)
        XCTAssertNil(
            try JSONDecoder().decode(ServerConfiguration.Config.self, from: automaticData)
                .dsparkConfidence
        )

        automatic.dsparkConfidence = 0.75
        let customData = try JSONEncoder().encode(automatic)
        XCTAssertEqual(
            try JSONDecoder().decode(ServerConfiguration.Config.self, from: customData)
                .dsparkConfidence,
            0.75
        )
    }

    func testAutomaticDSparkConfidenceTracksSamplingMode() {
        var config = ServerConfiguration.Config()
        XCTAssertEqual(config.automaticDSparkConfidence, 0.6)

        config.mtpExactSampling = true
        XCTAssertEqual(config.automaticDSparkConfidence, 0.8)
    }

    func testValidationRejectsAModelDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-model-directory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modelDirectory = directory.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: modelDirectory, withIntermediateDirectories: true)

        XCTAssertEqual(
            DS4SelectionValidation.modelError(for: modelDirectory.path),
            "Choose a model file, not a directory."
        )
    }

    /// Whitespace in the host is always a typo: ds4-server cannot bind it and
    /// URLComponents will not build a health-check URL from it. Validation
    /// names the field the user mistyped instead of letting a launch fail and
    /// reporting it as a URL problem.
    func testHostWithWhitespaceIsRejectedByName() {
        var config = ServerConfiguration.Config()

        for host in [" 0.0.0.0", "0.0.0.0 ", "0.0.0.0\t", " [::] ", "my host"] {
            config.host = host
            XCTAssertEqual(
                config.validationErrors(modelProfile: .unknown)[.host],
                "Host cannot contain whitespace",
                host
            )
        }

        // An all-whitespace host is empty, and must still say so rather than
        // complaining about the spaces it is entirely made of.
        config.host = "   "
        XCTAssertEqual(
            config.validationErrors(modelProfile: .unknown)[.host],
            "Host cannot be empty"
        )

        for host in ["0.0.0.0", "::", "[::]", "localhost", "192.168.1.10"] {
            config.host = host
            XCTAssertNil(config.validationErrors(modelProfile: .unknown)[.host], host)
        }
    }

    func testUnknownModelDoesNotValidateOrEmitModelSpecificTuning() {
        var config = ServerConfiguration.Config()
        config.serverPath = "/opt/ds4/ds4-server"
        config.mtpMode = .external
        config.mtpPath = ""
        XCTAssertTrue(config.validationErrors(modelProfile: .unknown).isEmpty)
        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/unknown.gguf",
            resolvedMTPPath: "",
            modelProfile: .unknown
        )
        XCTAssertFalse(args.contains("--mtp-model"))
    }

    func testNormalizationStoresSelectionPathsAbsolute() {
        var config = ServerConfiguration.Config()
        config.serverPath = "/opt/ds4/ds4-server"
        config.modelPath = "gguf/main.gguf"
        config.mtpPath = "gguf/support.gguf"
        config.visionPath = "gguf/vision.gguf"

        let normalized = config.normalized()

        XCTAssertEqual(normalized.serverPath, "/opt/ds4/ds4-server")
        XCTAssertEqual(normalized.modelPath, "/opt/ds4/gguf/main.gguf")
        XCTAssertEqual(normalized.mtpPath, "/opt/ds4/gguf/support.gguf")
        XCTAssertEqual(normalized.visionPath, "/opt/ds4/gguf/vision.gguf")
    }

    func testQwenNGramsInRAMRoundTripAndValidation() throws {
        var config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/qwen4-35b.gguf"
        )
        config.qwenNGramsInRAM = true
        config = config.storingCurrentModelProfile()

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ServerConfiguration.Config.self, from: data)
        XCTAssertTrue(decoded.qwenNGramsInRAM)

        let qwen435B = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 1_048_576,
            nextnPredictLayers: 1,
            embeddingLength: 2_048,
            hasNativeQwenNGrams: true
        )
        let restored = decoded.selectingModel(path: "/tmp/qwen4-35b.gguf", profile: qwen435B)
        XCTAssertTrue(restored.qwenNGramsInRAM)
        XCTAssertFalse(restored.restoringTuningDefaults(for: qwen435B).qwenNGramsInRAM)

        let supportedTarget = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: true
        )
        let unsupportedTarget = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: false
        )
        XCTAssertNil(config.validationErrors(modelProfile: qwen435B, launchTarget: supportedTarget)[.qwenNGramsInRAM])
        XCTAssertTrue(
            config.validationErrors(modelProfile: qwen435B, launchTarget: unsupportedTarget)[.qwenNGramsInRAM]?
                .contains("cannot preload Qwen4-35B-A3B n-grams into RAM") == true
        )

        let withoutNGrams = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            hasNativeQwenNGrams: false
        )
        XCTAssertEqual(
            config.validationErrors(modelProfile: withoutNGrams, launchTarget: supportedTarget)[.qwenNGramsInRAM],
            "This GGUF does not include native BF16 n-grams to preload into RAM"
        )
        XCTAssertNil(
            config.validationErrors(
                modelProfile: .from(architecture: "glm5-next"),
                launchTarget: unsupportedTarget
            )[.qwenNGramsInRAM]
        )
    }

    func testQwen435BBuiltInVisionNeedsNoVisionPath() {
        let builtIn = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            hasBuiltInQwenVision: true
        )
        func target(builtIn: Bool) -> DS4LaunchTarget {
            DS4LaunchTarget(
                gpuIsM4: false,
                serverHasM4QwenDefaults: false,
                serverHasLegacyM4QwenKernels: false,
                serverStreamsQwenExperts: true,
                serverLoadsBuiltInQwenVision: builtIn
            )
        }
        var config = ServerConfiguration.Config()
        config.visionEnabled = true
        config.visionPath = ""

        XCTAssertNil(config.validationErrors(modelProfile: builtIn, launchTarget: target(builtIn: true))[.visionPath])
        // Without the capability the encoder is still required.
        XCTAssertNotNil(config.validationErrors(modelProfile: builtIn, launchTarget: target(builtIn: false))[.visionPath])
        // The image budget is checked whether or not the toggle is on.
        config.visionEnabled = false
        config.qwenImageMaxTokens = 32
        XCTAssertNotNil(config.validationErrors(modelProfile: builtIn, launchTarget: target(builtIn: true))[.qwenImageMaxTokens])
        XCTAssertNil(config.validationErrors(modelProfile: builtIn, launchTarget: target(builtIn: false))[.qwenImageMaxTokens])
    }

    func testQwen435BConstraintsAndValidation() {
        let qwen435B = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 1_048_576,
            nextnPredictLayers: 1,
            embeddingLength: 2_048,
            hasNativeQwenNGrams: true
        )
        var config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/qwen4-35b.gguf"
        )
        config.qwenYarnFactor = .two
        XCTAssertEqual(
            config.integerConstraint(for: .ctxSize, modelProfile: qwen435B)?.maximum,
            2_097_152
        )
        config.ctxSize = 262_144
        XCTAssertEqual(
            config.integerConstraint(for: .prefillChunk, modelProfile: qwen435B)?.maximum,
            65_536
        )
        config.powerPercent = 90
        config.prefillChunk = 100_000
        config.visionEnabled = true
        config.visionPath = "/tmp/mmproj.gguf"
        config.qwenImageMaxTokens = 32
        config.ssdStreamingEnabled = true

        let errors = config.validationErrors(
            modelProfile: qwen435B,
            visionProfile: DS4VisionProfile(kind: .qwen38, architecture: "clip", projectionDimension: 2_048),
            launchTarget: .unknown
        )
        XCTAssertNotNil(errors[.powerPercent])
        XCTAssertNotNil(errors[.prefillChunk])
        XCTAssertNotNil(errors[.qwenImageMaxTokens])
        XCTAssertTrue(errors[.ssdStreamingEnabled]?.contains("cannot stream Qwen4-35B-A3B") == true)
        XCTAssertNil(errors[.serverPath])

        let olderServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: false,
            serverSupportsQwen435B: false
        )
        let currentServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: true,
            serverSupportsQwen435B: true
        )
        let basicConfig = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/qwen4-35b.gguf"
        )
        XCTAssertTrue(
            basicConfig.validationErrors(modelProfile: qwen435B, launchTarget: olderServer)[.serverPath]?
                .contains("does not support Qwen4-35B-A3B") == true
        )
        XCTAssertNil(
            basicConfig.validationErrors(modelProfile: qwen435B, launchTarget: currentServer)[.serverPath]
        )

        var withExternalMTP = ServerConfiguration.Config(modelPath: "/tmp/qwen4-35b.gguf")
        withExternalMTP.mtpMode = .dspark
        withExternalMTP = withExternalMTP.storingCurrentModelProfile()
        let repaired = withExternalMTP.selectingModel(path: "/tmp/qwen4-35b.gguf", profile: qwen435B)
        XCTAssertEqual(repaired.mtpMode, .off)
    }

    // MARK: - Tuning defaults

    func testRestoringTuningDefaultsPreservesOperationalSettings() {
        var current = ServerConfiguration.Config()
        current.serverPath = "~/custom/ds4-server"
        current.modelPath = "~/custom/model.gguf"
        current.host = "0.0.0.0"
        current.port = 9001
        current.corsEnabled = true
        current.mtpPath = "custom-mtp.gguf"
        current.kvDiskDir = "/var/tmp/kv"
        current.traceEnabled = true
        current.tracePath = "~/custom-trace.jsonl"
        current.logPath = "~/custom.log"
        current.logMaxSizeMB = 500
        current.launchAtLogin = true

        current.defaultTokens = 2_048
        current.ctxSize = 2_000_000
        current.threads = 8
        current.powerPercent = 75
        current.prefillChunk = 512
        current.warmWeights = true
        current.quality = true
        current.batchedSessions = 4
        current.mixedPrefillQuantum = 64
        current.ssdStreamingEnabled = true
        current.ssdStreamingCold = true
        current.ssdStreamingCacheExperts = "40GB"
        current.ssdStreamingFullLayers = 8
        current.ssdStreamingPreloadExperts = 12
        current.kvDiskEnabled = false
        current.kvDiskSpaceMB = 65_536
        current.kvCacheMinTokens = 1_024
        current.kvCacheColdMaxTokens = 60_000
        current.kvCacheContinuedIntervalTokens = 12_500
        current.kvCacheBoundaryTrimTokens = 16
        current.kvCacheBoundaryAlignTokens = 1_024
        current.kvCacheRejectDifferentQuant = true
        current.disableExactDSMLToolReplay = true
        current.toolMemoryMaxIDs = 50_000
        current.mtpDraft = 8
        current.mtpMargin = 5.0
        current.mtpEnabled = true

        var expected = ServerConfiguration.Config()
        DS4TuningProfile.defaults(for: DS4ModelFamily.unknown).applying(to: &expected)
        expected.serverPath = current.serverPath
        expected.modelPath = current.modelPath
        expected.host = current.host
        expected.port = current.port
        expected.corsEnabled = current.corsEnabled
        expected.mtpPath = current.mtpPath
        expected.kvDiskDir = current.kvDiskDir
        expected.traceEnabled = current.traceEnabled
        expected.tracePath = current.tracePath
        expected.logPath = current.logPath
        expected.logMaxSizeMB = current.logMaxSizeMB
        expected.launchAtLogin = current.launchAtLogin
        expected.modelProfiles[ServerConfiguration.Config.modelKey(
            for: current.modelPath,
            serverPath: current.serverPath
        )] = DS4TuningProfile(configuration: expected)

        XCTAssertEqual(current.restoringTuningDefaults(), expected)
    }

    func testDeepSeek41VisionValidationExplainsServerPinAndCheckpointMismatch() {
        let originalRevision = DS4Checkpoint.deepSeek41OriginalVisionRevision
        let revision1214 = "8108c1f477ea07125394e8be834696f6f9b13cfe"
        let model1214 = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            hasVisualRouterBiases: true,
            sourceRevision: revision1214
        )
        var originalModel = model1214
        originalModel.sourceRevision = originalRevision
        var unrevisionedModel = model1214
        unrevisionedModel.sourceRevision = nil
        let originalVision = DS4VisionProfile(
            kind: .deepSeek41,
            architecture: "deepseek4-vision",
            projectionDimension: 5_120,
            sourceRevision: originalRevision
        )
        let vision1214 = DS4VisionProfile(
            kind: .deepSeek41,
            architecture: "deepseek4-vision",
            projectionDimension: 5_120,
            sourceRevision: revision1214
        )
        let currentServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: true,
            serverSupportsQwen435B: true,
            serverPinsDeepSeek41VisionRevision: false
        )
        let olderServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: true,
            serverSupportsQwen435B: true,
            serverPinsDeepSeek41VisionRevision: true
        )

        var config = ServerConfiguration.Config(visionPath: "/tmp/v41-vision.gguf")
        config.visionEnabled = true

        XCTAssertNil(config.validationErrors(
            modelProfile: model1214,
            visionProfile: vision1214,
            launchTarget: currentServer
        )[.visionPath])

        XCTAssertTrue(
            config.validationErrors(
                modelProfile: model1214,
                visionProfile: originalVision,
                launchTarget: currentServer
            )[.visionPath]?.contains("different checkpoint") == true
        )

        XCTAssertTrue(
            config.validationErrors(
                modelProfile: unrevisionedModel,
                visionProfile: originalVision,
                launchTarget: currentServer
            )[.visionPath]?.contains("source revision metadata") == true
        )

        XCTAssertNil(config.validationErrors(
            modelProfile: originalModel,
            visionProfile: originalVision,
            launchTarget: olderServer
        )[.visionPath])

        XCTAssertNil(config.validationErrors(
            modelProfile: model1214,
            visionProfile: originalVision,
            launchTarget: olderServer
        )[.visionPath])

        XCTAssertNil(config.validationErrors(
            modelProfile: unrevisionedModel,
            visionProfile: originalVision,
            launchTarget: olderServer
        )[.visionPath])

        XCTAssertTrue(
            config.validationErrors(
                modelProfile: originalModel,
                visionProfile: vision1214,
                launchTarget: olderServer
            )[.visionPath]?.contains("only accepts the original") == true
        )

        XCTAssertTrue(
            config.validationErrors(
                modelProfile: model1214,
                visionProfile: vision1214,
                launchTarget: olderServer
            )[.visionPath]?.contains("update ds4-server") == true
        )
    }

    func testMistral5ConstraintsServerGateAndVisionValidation() {
        let nano = DS4ModelProfile(
            family: .mistral5Nano,
            architecture: "mistral5",
            contextLength: 262_144,
            blockCount: 44,
            expertCount: 512,
            nextnPredictLayers: 1,
            embeddingLength: 3_072,
            mistral5MoELayerCount: 28,
            hasBuiltInMistral5Vision: true
        )
        let olderServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: false
        )
        let externalOnlyServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: false
        )
        let currentServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true
        )

        var config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/mistral5-nano.gguf"
        )
        config.powerPercent = 80
        config.prefillChunk = 7_000
        config.batchedSessions = 2
        config.mtpMode = .embedded
        config.visionEnabled = true
        config.visionPath = ""

        let olderErrors = config.validationErrors(modelProfile: nano, launchTarget: olderServer)
        XCTAssertTrue(olderErrors[.serverPath]?.contains("does not support Mistral 5 Nano") == true)
        XCTAssertNotNil(olderErrors[.powerPercent])
        XCTAssertNotNil(olderErrors[.prefillChunk])
        XCTAssertNotNil(olderErrors[.batchedSessions])

        let currentErrors = config.validationErrors(modelProfile: nano, launchTarget: currentServer)
        XCTAssertNil(currentErrors[.serverPath])
        XCTAssertNil(currentErrors[.visionPath])

        let externalErrors = config.validationErrors(modelProfile: nano, launchTarget: externalOnlyServer)
        XCTAssertNotNil(externalErrors[.visionPath])

        XCTAssertEqual(
            config.integerConstraint(for: .prefillChunk, modelProfile: nano)?.maximum,
            6_553
        )
        XCTAssertEqual(
            config.numericTextConstraint(for: .ssdStreamingCacheExperts, modelProfile: nano)?.countMaximum,
            UInt64(28 * 512)
        )
    }

    func testTrellisModelRequiresTrellisCapableServer() {
        let nanoTQ2 = DS4ModelProfile(
            family: .mistral5Nano,
            architecture: "mistral5",
            contextLength: 262_144,
            usesTrellisExperts: true
        )
        let ds41TQ2 = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            contextLength: 1_048_576,
            usesTrellisExperts: true
        )
        let mistralWithoutTrellis = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true,
            serverSupportsTrellis: false
        )
        let olderWithoutMistral = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: false,
            serverSupportsTrellis: false
        )
        let trellisServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true,
            serverSupportsTrellis: true
        )

        let nanoConfig = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/mistral5-nano-tq2.gguf"
        )
        let nanoOldTrellisError = nanoConfig.validationErrors(
            modelProfile: nanoTQ2,
            launchTarget: mistralWithoutTrellis
        )[.serverPath]
        XCTAssertTrue(nanoOldTrellisError?.contains("TQ2 Mistral 5 Nano") == true)
        XCTAssertTrue(nanoOldTrellisError?.contains("update ds4-server") == true)

        let nanoNoMistralError = nanoConfig.validationErrors(
            modelProfile: nanoTQ2,
            launchTarget: olderWithoutMistral
        )[.serverPath]
        XCTAssertTrue(nanoNoMistralError?.contains("does not support Mistral 5 Nano") == true)

        XCTAssertNil(nanoConfig.validationErrors(
            modelProfile: nanoTQ2,
            launchTarget: trellisServer
        )[.serverPath])
        XCTAssertNil(nanoConfig.validationErrors(
            modelProfile: nanoTQ2,
            launchTarget: .unknown
        )[.serverPath])

        let ds41Config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/ds41-tq2.gguf"
        )
        let ds41OldTrellisError = ds41Config.validationErrors(
            modelProfile: ds41TQ2,
            launchTarget: mistralWithoutTrellis
        )[.serverPath]
        XCTAssertTrue(ds41OldTrellisError?.contains("TQ2 DeepSeek V4.1 Flash") == true)
        XCTAssertTrue(ds41OldTrellisError?.contains("update ds4-server") == true)
        XCTAssertNil(ds41Config.validationErrors(
            modelProfile: ds41TQ2,
            launchTarget: trellisServer
        )[.serverPath])
    }

    func testInitialSetupDisplayedServerErrorMatchesCompatibilityChecks() {
        let qwen435B = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 262_144
        )
        let nanoTQ2 = DS4ModelProfile(
            family: .mistral5Nano,
            architecture: "mistral5",
            contextLength: 262_144,
            usesTrellisExperts: true
        )
        let ds41TQ2 = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            contextLength: 1_048_576,
            usesTrellisExperts: true
        )
        let noQwenServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwen435B: false,
            serverSupportsMistral5: true,
            serverSupportsTrellis: false
        )
        let mistralWithoutTrellis = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true,
            serverSupportsTrellis: false
        )
        let olderWithoutMistral = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: false,
            serverSupportsTrellis: false
        )
        let trellisServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true,
            serverSupportsTrellis: true
        )

        XCTAssertEqual(
            InitialSetupView.displayedServerError(
                serverError: "Choose an executable ds4-server file.",
                modelProfile: nanoTQ2,
                launchTarget: mistralWithoutTrellis
            ),
            "Choose an executable ds4-server file."
        )
        XCTAssertNil(
            InitialSetupView.displayedServerError(
                serverError: nil,
                modelProfile: nil,
                launchTarget: olderWithoutMistral
            )
        )

        let qwenConfig = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/qwen4-35b.gguf"
        )
        let qwenError = InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: qwen435B,
            launchTarget: noQwenServer
        )
        XCTAssertEqual(
            qwenError,
            qwenConfig.validationErrors(modelProfile: qwen435B, launchTarget: noQwenServer)[.serverPath]
        )
        XCTAssertTrue(qwenError?.contains("does not support") == true)

        let nanoConfig = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/mistral5-nano-tq2.gguf"
        )
        let nanoTrellisError = InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: nanoTQ2,
            launchTarget: mistralWithoutTrellis
        )
        XCTAssertEqual(
            nanoTrellisError,
            nanoConfig.validationErrors(modelProfile: nanoTQ2, launchTarget: mistralWithoutTrellis)[.serverPath]
        )
        XCTAssertTrue(nanoTrellisError?.contains("TQ2 Mistral 5 Nano") == true)

        let nanoMistralError = InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: nanoTQ2,
            launchTarget: olderWithoutMistral
        )
        XCTAssertEqual(
            nanoMistralError,
            nanoConfig.validationErrors(modelProfile: nanoTQ2, launchTarget: olderWithoutMistral)[.serverPath]
        )
        XCTAssertTrue(nanoMistralError?.contains("does not support Mistral 5 Nano") == true)

        let ds41Config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/ds41-tq2.gguf"
        )
        let ds41TrellisError = InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: ds41TQ2,
            launchTarget: mistralWithoutTrellis
        )
        XCTAssertEqual(
            ds41TrellisError,
            ds41Config.validationErrors(modelProfile: ds41TQ2, launchTarget: mistralWithoutTrellis)[.serverPath]
        )
        XCTAssertTrue(ds41TrellisError?.contains("TQ2 DeepSeek V4.1 Flash") == true)

        XCTAssertNil(InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: nanoTQ2,
            launchTarget: trellisServer
        ))
        XCTAssertNil(InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: nanoTQ2,
            launchTarget: .unknown
        ))
        XCTAssertNil(InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: ds41TQ2,
            launchTarget: trellisServer
        ))
        XCTAssertNil(InitialSetupView.displayedServerError(
            serverError: nil,
            modelProfile: ds41TQ2,
            launchTarget: .unknown
        ))
    }
}
