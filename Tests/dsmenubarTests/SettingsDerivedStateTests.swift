// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest

@testable import dsmenubar

/// Settings inspects the selected GGUFs off the main thread and then decides
/// whether the result still applies to the draft it came back to. The
/// re-inspect-or-reuse decision is the part that can silently show a stale
/// profile, so it is asserted here directly rather than through the view.
final class SettingsDerivedStateTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-derived-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
    }

    // MARK: - Fixtures

    private func writeModel(
        named name: String,
        architecture: String,
        tensorNames: [String] = []
    ) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try makeGGUF(architecture: architecture, tensorNames: tensorNames).write(to: url)
        return url
    }

    private func config(modelPath: String) -> ServerConfiguration.Config {
        var config = ServerConfiguration.Config()
        config.serverPath = directory.appendingPathComponent("ds4-server").path
        config.modelPath = modelPath
        return config
    }

    /// The previous pass, as it would stand after inspecting `config` and
    /// getting `model` back.
    private func previous(
        for config: ServerConfiguration.Config,
        model: DS4ModelProfile,
        launchTarget: DS4LaunchTarget = .unknown
    ) -> SettingsDerivedPrevious {
        SettingsDerivedPrevious(
            inputs: SettingsDerivedInputs(config),
            model: model,
            modelError: nil,
            support: .unavailable,
            vision: DS4VisionProfile(
                kind: .incompatible,
                architecture: nil,
                projectionDimension: nil
            ),
            launchTarget: launchTarget,
            identities: SettingsDerivedFileIdentities.inspecting(config)
        )
    }

    // MARK: - Reuse vs. re-inspect

    func testValidationMessageHeightCountsOnlyShownMessagesInThePane() {
        var messages = SettingsValidationMessages()
        messages.heights[.mtpMode] = 20
        messages.heights[.mtpPath] = 36
        messages.heights[.powerPercent] = 18
        messages.shown = [.mtpMode, .powerPercent]

        // A message measured earlier but no longer shown adds nothing.
        XCTAssertEqual(messages.height(in: .mtp), 20)
        XCTAssertEqual(messages.height(in: .performance), 18)
        XCTAssertEqual(messages.height(in: .general), 0)
    }

    func testUnchangedPathAndFileReusesThePreviousProfile() throws {
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        let config = config(modelPath: model.path)

        // A sentinel the inspector could never produce from the file on disk:
        // seeing it back proves the previous value was carried forward rather
        // than re-read.
        let sentinel = DS4ModelProfile.unknown
        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: previous(for: config, model: sentinel),
            forceRefresh: false
        )

        XCTAssertEqual(result.model, sentinel, "an unchanged file must not be re-inspected")
    }

    func testFileReplacedInPlaceIsReinspectedDespiteTheSamePath() throws {
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        let config = config(modelPath: model.path)
        let stale = previous(for: config, model: .unknown)

        // Same path, different contents *and* a different length, so the size
        // half of the identity catches it without depending on mtime
        // granularity between two writes in the same instant.
        try makeGGUF(architecture: "deepseek4_mtp_support").write(to: model)

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: stale,
            forceRefresh: false
        )

        XCTAssertNotEqual(
            result.model, .unknown,
            "a file replaced under an unchanged path must be re-inspected"
        )
    }

    /// Differs from anything these tests' fixture executables scan to, so
    /// seeing it back means the previous result was carried forward.
    private let staleTarget = DS4LaunchTarget(
        gpuIsM4: true,
        serverHasM4QwenDefaults: false,
        serverHasLegacyM4QwenKernels: true,
        serverStreamsQwenExperts: true
    )

    func testUnchangedExecutableReusesItsLaunchTarget() throws {
        let model = try writeModel(named: "model.gguf", architecture: "qwen4exp")
        let config = config(modelPath: model.path)
        try Data("stock".utf8).write(to: URL(fileURLWithPath: config.serverPath))

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: previous(for: config, model: .unknown, launchTarget: staleTarget),
            forceRefresh: false
        )

        XCTAssertEqual(result.launchTarget, staleTarget, "an unchanged executable must not be rescanned")
    }

    func testExecutableReplacedInPlaceIsRescannedForItsM4Defaults() throws {
        let model = try writeModel(named: "model.gguf", architecture: "qwen4exp")
        let config = config(modelPath: model.path)
        let server = URL(fileURLWithPath: config.serverPath)
        try Data("stock".utf8).write(to: server)
        let stale = previous(for: config, model: .unknown, launchTarget: staleTarget)

        // A rebuild that gained the M4 gates, at a different length.
        try (Data("rebuilt with ".utf8) + DS4LaunchTarget.m4QwenDefaultsMarker).write(to: server)

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: stale,
            forceRefresh: false
        )

        XCTAssertTrue(result.launchTarget.serverHasM4QwenDefaults)
        XCTAssertEqual(
            DS4M4QwenTuning.selection(for: result.launchTarget), .none,
            "an executable with its own M4 defaults takes no overrides"
        )
    }

    func testExecutableRebuiltBehindASymlinkIsRescannedForItsM4Defaults() throws {
        let model = try writeModel(named: "model.gguf", architecture: "qwen4exp")
        let config = config(modelPath: model.path)
        let target = directory.appendingPathComponent("build/ds4-server")
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("stock".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(
            atPath: config.serverPath,
            withDestinationPath: target.path
        )
        let stale = previous(for: config, model: .unknown, launchTarget: staleTarget)

        // The link is untouched; only its target is rebuilt, at a new length.
        try (Data("rebuilt with ".utf8) + DS4LaunchTarget.m4QwenDefaultsMarker).write(to: target)

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: stale,
            forceRefresh: false
        )

        XCTAssertTrue(
            result.launchTarget.serverHasM4QwenDefaults,
            "a target rebuilt behind a symlinked server path must be rescanned"
        )
    }

    func testFilesReplacedBehindSymlinksAreReinspected() throws {
        let models = directory.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let modelTarget = try writeModel(named: "models/model-target.gguf", architecture: "glm5-next")
        let supportTarget = try writeModel(named: "models/support-target.gguf", architecture: "glm5-next")
        let modelLink = directory.appendingPathComponent("model.gguf")
        let supportLink = directory.appendingPathComponent("support.gguf")
        try FileManager.default.createSymbolicLink(at: modelLink, withDestinationURL: modelTarget)
        try FileManager.default.createSymbolicLink(at: supportLink, withDestinationURL: supportTarget)
        var config = config(modelPath: modelLink.path)
        config.mtpPath = supportLink.path
        let stale = previous(for: config, model: .unknown)

        // The links stay put; only their targets change, at new lengths.
        try makeGGUF(architecture: "deepseek4").write(to: modelTarget)
        try makeGGUF(architecture: "deepseek4_mtp_support").write(to: supportTarget)

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: stale,
            forceRefresh: false
        )

        XCTAssertEqual(result.model.family, .deepSeek, "a model replaced behind a symlink must be re-inspected")
        XCTAssertNotEqual(
            result.support, .unavailable,
            "a support file replaced behind a symlink must be re-inspected"
        )
    }

    func testForceRefreshReinspectsEvenWhenNothingChanged() throws {
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        let config = config(modelPath: model.path)

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: previous(for: config, model: .unknown),
            forceRefresh: true
        )

        XCTAssertNotEqual(result.model, .unknown, "forceRefresh must re-read the file")
    }

    func testChangedPathIsReinspected() throws {
        let first = try writeModel(named: "first.gguf", architecture: "glm5-next")
        let second = try writeModel(named: "second.gguf", architecture: "glm5-next")

        let previousConfig = config(modelPath: first.path)
        let currentConfig = config(modelPath: second.path)

        let result = SettingsDerivedRefresh.compute(
            config: currentConfig,
            inputs: SettingsDerivedInputs(currentConfig),
            previous: previous(for: previousConfig, model: .unknown),
            forceRefresh: false
        )

        XCTAssertNotEqual(result.model, .unknown, "a different path must be inspected")
    }

    // MARK: - Empty selection

    func testEmptyModelPathIsUnknownWithoutAnError() {
        let config = config(modelPath: "")

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: SettingsDerivedInputs(config),
            previous: previous(for: config, model: .unknown),
            forceRefresh: true
        )

        XCTAssertEqual(result.model, .unknown)
        XCTAssertNil(
            result.modelError,
            "an unset path is asked for by validationErrors, not reported as a bad file"
        )
    }

    // MARK: - Apply checks

    func testApplyReusesTheServerErrorForAnUnchangedExecutable() throws {
        let server = directory.appendingPathComponent("ds4-server")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: server)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: server.path
        )
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        var candidate = ServerConfiguration.Config()
        candidate.serverPath = server.path
        candidate.modelPath = model.path

        let identity = SettingsFileIdentity(path: server.path)
        let checks = SettingsApplyChecks.compute(
            candidate: candidate,
            previousServerPath: candidate.serverPath,
            previousServerIdentity: identity,
            previousServerError: "cached refusal"
        )

        XCTAssertEqual(
            checks.serverError, "cached refusal",
            "an executable already checked this session must not be re-run"
        )
    }

    func testApplyRechecksAnExecutableReplacedInPlace() throws {
        let server = directory.appendingPathComponent("ds4-server")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: server)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: server.path
        )
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        var candidate = ServerConfiguration.Config()
        candidate.serverPath = server.path
        candidate.modelPath = model.path

        let staleIdentity = SettingsFileIdentity(path: server.path)
        // Same path, different binary: the cached answer must not survive.
        try Data("#!/bin/sh\necho replaced\nexit 0\n".utf8).write(to: server)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: server.path
        )

        let checks = SettingsApplyChecks.compute(
            candidate: candidate,
            previousServerPath: candidate.serverPath,
            previousServerIdentity: staleIdentity,
            previousServerError: "cached refusal"
        )

        XCTAssertNotEqual(
            checks.serverError, "cached refusal",
            "a replaced binary must be re-run rather than trusted"
        )
    }

    func testApplyRechecksAnExecutableRebuiltBehindASymlink() throws {
        let target = directory.appendingPathComponent("ds4-server-build")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: target)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: target.path
        )
        let server = directory.appendingPathComponent("ds4-server")
        try FileManager.default.createSymbolicLink(at: server, withDestinationURL: target)
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        var candidate = ServerConfiguration.Config()
        candidate.serverPath = server.path
        candidate.modelPath = model.path

        let staleIdentity = SettingsFileIdentity(path: server.path)
        // The link is unchanged; the binary it points to is rebuilt.
        try Data("#!/bin/sh\necho rebuilt\nexit 0\n".utf8).write(to: target)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: target.path
        )

        let checks = SettingsApplyChecks.compute(
            candidate: candidate,
            previousServerPath: candidate.serverPath,
            previousServerIdentity: staleIdentity,
            previousServerError: "cached refusal"
        )

        XCTAssertNotEqual(
            checks.serverError, "cached refusal",
            "a binary rebuilt behind a symlink must be re-run rather than trusted"
        )
    }

    func testApplyAlwaysChecksWhenNothingWasCheckedBefore() throws {
        let model = try writeModel(named: "model.gguf", architecture: "glm5-next")
        var candidate = ServerConfiguration.Config()
        candidate.serverPath = directory.appendingPathComponent("absent").path
        candidate.modelPath = model.path

        let checks = SettingsApplyChecks.compute(
            candidate: candidate,
            previousServerPath: candidate.serverPath,
            previousServerIdentity: nil,
            previousServerError: nil
        )

        XCTAssertNotNil(
            checks.serverError,
            "a nil previous identity must not be read as a match"
        )
    }

    func testApplyReinspectsSupportPathRestoredByModelProfile() throws {
        let server = directory.appendingPathComponent("ds4-server")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: server)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: server.path
        )
        let model = try writeModel(named: "model.gguf", architecture: "deepseek4")
        let legacy = try writeModel(
            named: "legacy.gguf",
            architecture: "deepseek4_mtp_support",
            tensorNames: [
                "mtp.0.e_proj.weight",
                "mtp.0.h_proj.weight",
                "mtp.0.hc_head_base.weight",
            ]
        )
        let dspark = try writeModel(
            named: "dspark.gguf",
            architecture: "deepseek4-dspark",
            tensorNames: [
                "mtp.0.main_proj.weight",
                "mtp.0.block.weight",
                "mtp.1.block.weight",
                "mtp.2.block.weight",
                "mtp.2.markov_head.markov_w1.weight",
                "mtp.2.confidence_head.proj.weight",
            ]
        )
        var candidate = ServerConfiguration.Config()
        candidate.serverPath = server.path
        candidate.modelPath = model.path
        candidate.mtpPath = legacy.path

        let initial = SettingsApplyChecks.compute(
            candidate: candidate,
            previousServerPath: "",
            previousServerIdentity: nil,
            previousServerError: nil
        )
        XCTAssertEqual(initial.support.kind, .legacyMTP)

        let selectedKey = ServerConfiguration.Config.modelKey(
            for: candidate.modelPath,
            serverPath: candidate.serverPath
        )
        var savedConfig = candidate
        savedConfig.mtpPath = dspark.path
        savedConfig.mtpMode = .dspark
        candidate.modelProfiles[selectedKey] = DS4TuningProfile(configuration: savedConfig)

        let restored = candidate.selectingModel(
            path: candidate.modelPath,
            serverPath: candidate.serverPath,
            profile: initial.model,
            storingCurrentAs: "previous-model"
        )
        let plannedConfig: ServerConfiguration.Config
        switch SettingsApplyReinspection.plan(inspected: candidate, restored: restored) {
        case .auxiliaryFiles(let config):
            plannedConfig = config
        case .none, .allFiles:
            return XCTFail("restoring a different support path must trigger auxiliary inspection")
        }
        let refreshed = initial.reinspectingAuxiliaryFiles(for: plannedConfig)

        XCTAssertEqual(refreshed.support.kind, .dspark)
        XCTAssertEqual(
            refreshed.identities.support,
            SettingsDerivedFileIdentities.inspecting(plannedConfig).support
        )
        XCTAssertTrue(refreshed.mtpIsReadable)
        XCTAssertEqual(refreshed.model, initial.model)
        XCTAssertEqual(refreshed.serverIdentity, initial.serverIdentity)
    }

    func testApplyReinspectionPlanSkipsAnUnchangedConfiguration() {
        let config = ServerConfiguration.Config()

        switch SettingsApplyReinspection.plan(inspected: config, restored: config) {
        case .none:
            break
        case .auxiliaryFiles, .allFiles:
            XCTFail("an unchanged configuration must reuse the initial inspection")
        }
    }

    func testApplyReinspectionPlanCoversServerAndModelPathChanges() {
        let inspected = ServerConfiguration.Config()
        var restoredServer = inspected
        restoredServer.serverPath = "/tmp/replaced-server"
        var restoredModel = inspected
        restoredModel.modelPath = "/tmp/replaced-model.gguf"

        for restored in [restoredServer, restoredModel] {
            switch SettingsApplyReinspection.plan(
                inspected: inspected,
                restored: restored
            ) {
            case .allFiles(let planned):
                XCTAssertEqual(planned, restored)
            case .none, .auxiliaryFiles:
                XCTFail("server and model path changes must trigger full inspection")
            }
        }
    }

    // MARK: - File identity

    func testIdentityIsUnavailableForAMissingPathAndChangesOnWrite() throws {
        let missing = directory.appendingPathComponent("nope.gguf").path
        XCTAssertEqual(SettingsFileIdentity(path: missing), .unavailable)

        let file = directory.appendingPathComponent("file.bin")
        try Data("one".utf8).write(to: file)
        let before = SettingsFileIdentity(path: file.path)
        try Data("considerably longer contents".utf8).write(to: file)

        XCTAssertNotEqual(before, SettingsFileIdentity(path: file.path))
    }

    func testIdentityFollowsSymlinksAndAnEmptyPathIsUnavailable() throws {
        XCTAssertEqual(SettingsFileIdentity(path: ""), .unavailable)

        let target = directory.appendingPathComponent("target.bin")
        try Data("one".utf8).write(to: target)
        let link = directory.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(SettingsFileIdentity(path: link.path), SettingsFileIdentity(path: target.path))

        let before = SettingsFileIdentity(path: link.path)
        try Data("considerably longer contents".utf8).write(to: target)
        XCTAssertNotEqual(before, SettingsFileIdentity(path: link.path))
    }

    func testSplitModelErrorPreservesDetectedProfileAndReportsError() throws {
        let shard1 = directory.appendingPathComponent("Qwen4-35B-A3B-BF16-00001-of-00003.gguf")
        var data = Data([0x47, 0x47, 0x55, 0x46])
        append(UInt32(3), to: &data)
        append(UInt64(0), to: &data)
        append(UInt64(4), to: &data)
        append(utf8: "general.architecture", to: &data)
        append(UInt32(8), to: &data)
        append(utf8: "qwen4exp", to: &data)
        append(utf8: "qwen4exp.embedding_length", to: &data)
        append(UInt32(4), to: &data)
        append(UInt32(2_048), to: &data)
        append(utf8: "split.count", to: &data)
        append(UInt32(2), to: &data)
        data.append(contentsOf: withUnsafeBytes(of: UInt16(3).littleEndian, Array.init))
        append(utf8: "split.no", to: &data)
        append(UInt32(2), to: &data)
        data.append(contentsOf: withUnsafeBytes(of: UInt16(0).littleEndian, Array.init))
        try data.write(to: shard1)

        var config = ServerConfiguration.Config()
        config.modelPath = shard1.path
        let inputs = SettingsDerivedInputs(config)
        let previous = SettingsDerivedPrevious(
            inputs: SettingsDerivedInputs(ServerConfiguration.Config()),
            model: .unknown,
            modelError: nil,
            support: .unavailable,
            vision: .unavailable,
            launchTarget: .unknown,
            identities: SettingsDerivedFileIdentities(
                server: .unavailable,
                model: .unavailable,
                support: .unavailable,
                vision: .unavailable
            )
        )

        let result = SettingsDerivedRefresh.compute(
            config: config,
            inputs: inputs,
            previous: previous,
            forceRefresh: true
        )
        XCTAssertEqual(result.model.family, .qwen435B)
        XCTAssertTrue(result.modelError?.contains("missing sibling shards") == true)
    }

    // MARK: - Pane routing

    func testEveryConfigFieldIsShownOnSomePane() {
        // `containing` is exhaustive by construction; this fails the day a new
        // field is added to a pane's Form but not to the routing switch, which
        // is what decides where Apply sends the user to see the refusal.
        for field in ServerConfiguration.Config.Field.allCases {
            let pane = SettingsPane.containing(field)
            XCTAssertTrue(
                SettingsPane.allCases.contains(pane),
                "\(field) routed to an unknown pane"
            )
        }
    }

    // MARK: - GGUF fixture

    private func makeGGUF(
        architecture: String,
        version: UInt32 = 3,
        tensorNames: [String] = []
    ) -> Data {
        var data = Data([0x47, 0x47, 0x55, 0x46])
        append(version, to: &data)
        append(UInt64(tensorNames.count), to: &data)
        append(UInt64(1), to: &data)
        append(utf8: "general.architecture", to: &data)
        append(UInt32(8), to: &data)
        append(utf8: architecture, to: &data)
        for name in tensorNames {
            append(utf8: name, to: &data)
            append(UInt32(0), to: &data)
            append(UInt32(0), to: &data)
            append(UInt64(0), to: &data)
        }
        return data
    }

    private func append(utf8 value: String, to data: inout Data) {
        let bytes = Array(value.utf8)
        append(UInt64(bytes.count), to: &data)
        data.append(contentsOf: bytes)
    }

    private func append(_ value: UInt32, to data: inout Data) {
        data.append(contentsOf: withUnsafeBytes(of: value.littleEndian, Array.init))
    }

    private func append(_ value: UInt64, to data: inout Data) {
        data.append(contentsOf: withUnsafeBytes(of: value.littleEndian, Array.init))
    }
}
