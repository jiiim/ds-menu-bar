// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest

@testable import dsmenubar

final class M4QwenTuningTests: XCTestCase {
    private let q4Types: Set<UInt32> = [12, 39]
    // IQ2_XXS/Q2_K trunk, Q4_K/MXFP4 MTP layer.
    private let q2Types: Set<UInt32> = [10, 12, 16, 39]

    private func target(
        gpuIsM4: Bool = true,
        m4Defaults: Bool = false,
        legacyKernels: Bool = false,
        streamsQwen: Bool = false,
        ngramsInRAM: Bool = false,
        qwen435B: Bool? = nil,
        streamsQwenBF16: Bool = false,
        builtInVision: Bool = false,
        mistral5: Bool? = nil,
        builtInMistral5Vision: Bool = false,
        trellis: Bool? = nil
    ) -> DS4LaunchTarget {
        DS4LaunchTarget(
            gpuIsM4: gpuIsM4,
            serverHasM4QwenDefaults: m4Defaults,
            serverHasLegacyM4QwenKernels: legacyKernels,
            serverStreamsQwenExperts: streamsQwen,
            serverSupportsQwenNGramsInRAM: ngramsInRAM,
            serverSupportsQwen435B: qwen435B,
            serverStreamsQwenBF16Experts: streamsQwenBF16,
            serverLoadsBuiltInQwenVision: builtInVision,
            serverSupportsMistral5: mistral5,
            serverLoadsBuiltInMistral5Vision: builtInMistral5Vision,
            serverSupportsTrellis: trellis
        )
    }

    func testDeviceNameFollowsDS4sM4Test() {
        for name in ["Apple M4", "Apple M4 Pro", "Apple M4 Max"] {
            XCTAssertTrue(DS4M4QwenTuning.isM4(deviceName: name), name)
        }
        for name in ["", "Apple M3 Ultra", "Apple M5 Max", "Apple M40", "Apple M4Max", "AMD Radeon Pro"] {
            XCTAssertFalse(DS4M4QwenTuning.isM4(deviceName: name), name)
        }
    }

    func testSelectionFollowsTheBuild() {
        XCTAssertEqual(DS4M4QwenTuning.selection(for: target()), .full)
        XCTAssertEqual(DS4M4QwenTuning.selection(for: target(legacyKernels: true)), .compatible)
        XCTAssertEqual(DS4M4QwenTuning.selection(for: target(m4Defaults: true)), .none)
        XCTAssertEqual(DS4M4QwenTuning.selection(for: target(m4Defaults: true, legacyKernels: true)), .none)
        XCTAssertEqual(DS4M4QwenTuning.selection(for: target(gpuIsM4: false)), .none)
        XCTAssertEqual(DS4M4QwenTuning.selection(for: .unknown), .none)
    }

    func testBuildsWithoutM4TuningTakeEveryOverride() {
        let q4 = DS4M4QwenTuning.environment(routedExpertTypes: q4Types, target: target())
        XCTAssertEqual(q4.count, 12)
        XCTAssertEqual(q4["DS4_QWEN4_MOE_MV_NSG"], "16")
        XCTAssertEqual(q4["DS4_QWEN4_Q4K_MID_NR"], "1")
        XCTAssertEqual(Set(q4.keys), Set(DS4M4QwenTuning.environmentKeys))

        // Eight groups stay for the low-bit rows, and the Q4_K pair measured
        // flat on the Q2 pack's MTP layer.
        let q2 = DS4M4QwenTuning.environment(routedExpertTypes: q2Types, target: target())
        XCTAssertEqual(q2.count, 9)
        XCTAssertNil(q2["DS4_QWEN4_MOE_MV_NSG"])
        XCTAssertNil(q2["DS4_QWEN4_Q4K_MID_NR"])
        XCTAssertEqual(q2["DS4_QWEN4_MOE_MV_SPECIALIZE"], "1")
    }

    func testBuildsWithLegacyM4KernelsKeepThem() {
        let conflicting = Set(DS4M4QwenTuning.legacyConflictingEnvironment.keys)
            .union(DS4M4QwenTuning.mxfp4GroupEnvironment.keys)
        let q4 = DS4M4QwenTuning.environment(routedExpertTypes: q4Types, target: target(legacyKernels: true))
        XCTAssertEqual(q4.count, 8)
        XCTAssertTrue(Set(q4.keys).isDisjoint(with: conflicting))
        XCTAssertEqual(q4["DS4_QWEN4_Q4K_MID_NSG"], "4")

        let q2 = DS4M4QwenTuning.environment(routedExpertTypes: q2Types, target: target(legacyKernels: true))
        XCTAssertEqual(q2, DS4M4QwenTuning.compatibleEnvironment)
        XCTAssertEqual(q2.count, 6)
    }

    func testBuildsWithM4DefaultsOrOtherGPUsTakeNothing() {
        for types in [q4Types, q2Types] {
            XCTAssertEqual(DS4M4QwenTuning.environment(routedExpertTypes: types, target: target(m4Defaults: true)), [:])
            XCTAssertEqual(DS4M4QwenTuning.environment(routedExpertTypes: types, target: target(gpuIsM4: false)), [:])
        }
    }

    func testUnmeasuredOrMissingExpertTypesTakeNothing() {
        XCTAssertEqual(DS4M4QwenTuning.environment(routedExpertTypes: nil, target: target()), [:])
        XCTAssertEqual(DS4M4QwenTuning.environment(routedExpertTypes: [], target: target()), [:])
        // Q8_0 experts: no measurement covers forcing these choices on them.
        XCTAssertEqual(DS4M4QwenTuning.environment(routedExpertTypes: [8, 12, 39], target: target()), [:])
    }

    func testQ4WarnsWhereItCannotLoadResident() throws {
        let gibibyte = UInt64(1_024 * 1_024 * 1_024)
        let q4 = DS4ModelProfile(family: .qwen38, architecture: "qwen4exp", routedExpertTypes: q4Types)
        let q2 = DS4ModelProfile(family: .qwen38, architecture: "qwen4exp", routedExpertTypes: q2Types)
        let streaming = target(streamsQwen: true)
        func warning(_ model: DS4ModelProfile, _ gib: UInt64, on: DS4LaunchTarget, streamingOn: Bool = false) -> String? {
            model.residentMemoryWarning(
                ssdStreamingEnabled: streamingOn,
                target: on,
                physicalMemoryBytes: gib * gibibyte
            )
        }

        XCTAssertTrue(try XCTUnwrap(warning(q4, 64, on: streaming)).contains("Turn on SSD streaming"))
        XCTAssertTrue(try XCTUnwrap(warning(q4, 64, on: target())).contains("update ds4-server"))
        XCTAssertNil(warning(q4, 64, on: streaming, streamingOn: true))
        // The toggle alone streams nothing on a build that cannot.
        XCTAssertNotNil(warning(q4, 64, on: target(), streamingOn: true))
        XCTAssertNil(warning(q4, 96, on: streaming))
        XCTAssertNil(warning(q2, 64, on: streaming))
        XCTAssertNil(warning(.from(architecture: "glm5-next"), 64, on: streaming))
    }

    func testQwen435BAndNGramsInRAMResidentMemoryWarnings() throws {
        let gibibyte = UInt64(1_024 * 1_024 * 1_024)
        let qwen4BF16 = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            hasNativeQwenNGrams: true,
            routedExpertTypes: [DS4ModelProfile.bf16TensorType]
        )
        let qwen4Q4 = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            hasNativeQwenNGrams: true,
            routedExpertTypes: [12]
        )
        let qwen38Q2 = DS4ModelProfile(
            family: .qwen38,
            architecture: "qwen4exp",
            hasNativeQwenNGrams: true,
            routedExpertTypes: q2Types
        )
        let fullTarget = target(streamsQwen: true, ngramsInRAM: true)
        func warning(
            _ model: DS4ModelProfile,
            _ gib: UInt64,
            on: DS4LaunchTarget = fullTarget,
            streamingOn: Bool = false,
            ngramsOn: Bool = false
        ) -> String? {
            model.residentMemoryWarning(
                ssdStreamingEnabled: streamingOn,
                qwenNGramsInRAM: ngramsOn,
                target: on,
                physicalMemoryBytes: gib * gibibyte
            )
        }

        let qwen4SplitBF16 = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            hasNativeQwenNGrams: true,
            routedExpertTypes: [DS4ModelProfile.bf16TensorType],
            isSplitQwenModel: true
        )

        XCTAssertTrue(try XCTUnwrap(warning(qwen4BF16, 64)).contains("too much for this Mac's memory"))
        XCTAssertTrue(try XCTUnwrap(warning(qwen4BF16, 96)).contains("little room for context"))
        // A server that streams quantized experts but not BF16 ones leaves the
        // toggle with nothing to do, so the advice is the Q4 model or an update.
        let bf16Warning = try XCTUnwrap(warning(qwen4BF16, 64, streamingOn: true))
        XCTAssertTrue(bf16Warning.hasSuffix("Choose the Q4 model, or update ds4-server to stream BF16 from SSD."))
        XCTAssertFalse(qwen4BF16.supportsSSDStreaming(on: fullTarget))
        XCTAssertTrue(qwen4Q4.supportsSSDStreaming(on: fullTarget))
        // A server with no streaming at all has no update to suggest streaming.
        let noStreaming = target(streamsQwen: false)
        XCTAssertTrue(try XCTUnwrap(warning(qwen4BF16, 64, on: noStreaming)).hasSuffix("Choose the Q4 model."))
        // A server that streams BF16 experts takes the toggle, as it does for Q4.
        let bf16Target = target(streamsQwen: true, ngramsInRAM: true, streamsQwenBF16: true)
        XCTAssertTrue(qwen4BF16.supportsSSDStreaming(on: bf16Target))
        XCTAssertTrue(
            try XCTUnwrap(warning(qwen4BF16, 64, on: bf16Target))
                .hasSuffix("Turn on SSD streaming on the Performance pane, or choose the Q4 model.")
        )
        XCTAssertNil(warning(qwen4BF16, 64, on: bf16Target, streamingOn: true))
        XCTAssertNil(warning(qwen4BF16, 96, on: bf16Target, streamingOn: true))
        XCTAssertNil(warning(qwen4BF16, 128))
        XCTAssertTrue(try XCTUnwrap(warning(qwen4BF16, 128, ngramsOn: true)).contains("BF16 n-grams"))
        XCTAssertNil(warning(qwen4BF16, 192, ngramsOn: true))

        let split96 = try XCTUnwrap(warning(qwen4SplitBF16, 96))
        XCTAssertTrue(split96.hasSuffix("Choose the Q4 model."))
        XCTAssertNotNil(warning(qwen4SplitBF16, 96, streamingOn: true))
        // ds4 refuses streaming on a split GGUF whatever the server supports.
        XCTAssertFalse(qwen4SplitBF16.supportsSSDStreaming(on: bf16Target))
        XCTAssertTrue(try XCTUnwrap(warning(qwen4SplitBF16, 96, on: bf16Target)).hasSuffix("Choose the Q4 model."))
        XCTAssertNil(warning(qwen4SplitBF16, 128))
        XCTAssertTrue(try XCTUnwrap(warning(qwen4SplitBF16, 128, ngramsOn: true)).contains("BF16 n-grams"))

        XCTAssertTrue(try XCTUnwrap(warning(qwen4Q4, 24)).contains("Turn on SSD streaming"))
        XCTAssertNil(warning(qwen4Q4, 64))
        XCTAssertTrue(try XCTUnwrap(warning(qwen4Q4, 64, ngramsOn: true)).contains("BF16 n-grams"))
        XCTAssertNil(warning(qwen4Q4, 96, ngramsOn: true))
        XCTAssertTrue(
            try XCTUnwrap(warning(qwen4Q4, 48, streamingOn: true, ngramsOn: true)).contains("BF16 n-grams")
        )
        XCTAssertTrue(
            try XCTUnwrap(warning(qwen4Q4, 64, streamingOn: true, ngramsOn: true)).contains("little room")
        )
        XCTAssertTrue(
            try XCTUnwrap(warning(qwen4Q4, 48, streamingOn: true, ngramsOn: true)).contains("more than this Mac has")
        )
        XCTAssertNil(warning(qwen4Q4, 96, streamingOn: true, ngramsOn: true))

        XCTAssertNil(warning(qwen38Q2, 64))
        XCTAssertTrue(try XCTUnwrap(warning(qwen38Q2, 64, ngramsOn: true)).contains("BF16 n-grams"))
        // The 95 GiB table and the Q2 weights exceed 128 GB, streaming or not.
        for streamingOn in [false, true] {
            let warning128 = try XCTUnwrap(warning(qwen38Q2, 128, streamingOn: streamingOn, ngramsOn: true))
            XCTAssertTrue(warning128.contains("about 95 GiB"))
            XCTAssertTrue(warning128.contains("more than this Mac has"))
        }
        XCTAssertNil(warning(qwen38Q2, 192, ngramsOn: true))
    }

    func testInspectionReadsEachCapabilityFromTheExecutable() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-target-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func write(_ name: String, _ parts: [Data]) throws -> String {
            let url = directory.appendingPathComponent(name)
            try parts.reduce(Data("\0Apple M5\0Apple M3 Ultra\0".utf8), +).write(to: url)
            return url.path
        }

        let stock = try write("stock", [Data("Apple M4 Max\0".utf8)])
        XCTAssertEqual(
            DS4LaunchTarget.inspecting(serverPath: stock, gpuIsM4: true),
            target(qwen435B: false, mistral5: false, trellis: false)
        )

        let legacy = try write("legacy", DS4LaunchTarget.legacyM4QwenKernelMarkers + [
            DS4LaunchTarget.qwenExpertStreamingMarker,
            DS4LaunchTarget.qwenNGramsInRAMMarker,
            DS4LaunchTarget.qwen435BMarker
        ])
        XCTAssertEqual(
            DS4LaunchTarget.inspecting(serverPath: legacy, gpuIsM4: true),
            target(legacyKernels: true, streamsQwen: true, ngramsInRAM: true, qwen435B: true, mistral5: false, trellis: false)
        )

        // A rename of the others must not make the build read as older.
        for (index, marker) in DS4LaunchTarget.legacyM4QwenKernelMarkers.enumerated() {
            let partial = try write("partial\(index)", [marker])
            XCTAssertTrue(DS4LaunchTarget.inspecting(serverPath: partial).serverHasLegacyM4QwenKernels)
        }

        // Both Qwen4-35B capabilities come from the one help string.
        let builtIn = try write("builtin", [DS4LaunchTarget.qwenBuiltInVisionMarker])
        let builtInTarget = DS4LaunchTarget.inspecting(serverPath: builtIn, gpuIsM4: true)
        XCTAssertTrue(builtInTarget.serverStreamsQwenBF16Experts)
        XCTAssertTrue(builtInTarget.serverLoadsBuiltInQwenVision)
        XCTAssertFalse(builtInTarget.serverStreamsQwenExperts)
        XCTAssertFalse(DS4LaunchTarget.inspecting(serverPath: stock).serverStreamsQwenBF16Experts)
        XCTAssertFalse(DS4LaunchTarget.inspecting(serverPath: legacy).serverLoadsBuiltInQwenVision)

        let gated = try write("gated", [DS4LaunchTarget.m4QwenDefaultsMarker])
        XCTAssertTrue(DS4LaunchTarget.inspecting(serverPath: gated).serverHasM4QwenDefaults)

        let pinnedV41 = try write("pinned-v41", [DS4LaunchTarget.deepSeek41PinnedVisionRevisionMarker])
        XCTAssertTrue(DS4LaunchTarget.inspecting(serverPath: pinnedV41).serverPinsDeepSeek41VisionRevision)
        XCTAssertFalse(DS4LaunchTarget.inspecting(serverPath: stock).serverPinsDeepSeek41VisionRevision)

        let mistral5Initial = try write("mistral5-initial", [DS4LaunchTarget.mistral5Marker])
        let initialTarget = DS4LaunchTarget.inspecting(serverPath: mistral5Initial)
        XCTAssertEqual(initialTarget.serverSupportsMistral5, true)
        XCTAssertFalse(initialTarget.serverLoadsBuiltInMistral5Vision)

        let mistral5Current = try write("mistral5-current", [
            DS4LaunchTarget.mistral5Marker,
            DS4LaunchTarget.mistral5BuiltInVisionMarker
        ])
        let currentMistralTarget = DS4LaunchTarget.inspecting(serverPath: mistral5Current)
        XCTAssertEqual(currentMistralTarget.serverSupportsMistral5, true)
        XCTAssertTrue(currentMistralTarget.serverLoadsBuiltInMistral5Vision)
        XCTAssertEqual(currentMistralTarget.serverSupportsTrellis, false)

        let trellisServer = try write("mistral5-trellis", [
            DS4LaunchTarget.mistral5Marker,
            DS4LaunchTarget.mistral5BuiltInVisionMarker
        ] + DS4LaunchTarget.trellisMarkers)
        let trellisTarget = DS4LaunchTarget.inspecting(serverPath: trellisServer)
        XCTAssertEqual(trellisTarget.serverSupportsMistral5, true)
        XCTAssertTrue(trellisTarget.serverLoadsBuiltInMistral5Vision)
        XCTAssertEqual(trellisTarget.serverSupportsTrellis, true)

        // Matching either marker avoids losing trellis detection if upstream
        // rewords the pair-validation error message.
        for (index, marker) in DS4LaunchTarget.trellisMarkers.enumerated() {
            let partial = try write("trellis-partial\(index)", [marker])
            XCTAssertEqual(
                DS4LaunchTarget.inspecting(serverPath: partial).serverSupportsTrellis,
                true
            )
        }

        let missing = directory.appendingPathComponent("missing").path
        XCTAssertEqual(
            DS4LaunchTarget.inspecting(serverPath: missing, gpuIsM4: false),
            .unknown
        )
        XCTAssertNil(DS4LaunchTarget.unknown.serverSupportsTrellis)
    }
}
