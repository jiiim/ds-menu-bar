// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest

@testable import dsmenubar

final class ModelSupportTests: XCTestCase {
    func testMTPModeTitlesUseUserFacingNames() {
        XCTAssertEqual(MTPMode.off.title, "Off")
        XCTAssertEqual(MTPMode.dspark.title, "DSpark")
        XCTAssertEqual(MTPMode.external.title, "Legacy MTP")
    }

    func testGGUFArchitectureMapsToModelFamily() throws {
        XCTAssertEqual(try inspect(architecture: "glm5-next").family, .glm53Flash)
        XCTAssertEqual(try inspect(architecture: "glm-dsa").family, .glm5Full)
        let deepSeekV4 = try inspect(architecture: "deepseek4")
        XCTAssertEqual(deepSeekV4.family, .deepSeek)
        XCTAssertEqual(deepSeekV4.displayName, "DeepSeek V4")
        XCTAssertTrue(try inspect(architecture: "deepseek4_mtp_support").isSupportArtifact)
        XCTAssertTrue(try inspect(architecture: "deepseek4-dspark").isSupportArtifact)
        XCTAssertTrue(try inspect(architecture: "deepseek41-dspark").isSupportArtifact)
        XCTAssertTrue(try inspect(architecture: "glm5-next-vision").isSupportArtifact)
        XCTAssertEqual(try inspect(architecture: "qwen3-next").family, .unknown)
    }

    func testNewArchitecturesAndAuxiliaryFilesAreRecognized() throws {
        XCTAssertEqual(try inspect(architecture: "deepseek41").family, .deepSeek41)
        XCTAssertEqual(try inspect(architecture: "qwen4exp").family, .qwen38)
        XCTAssertTrue(try inspect(architecture: "deepseek4-vision").isSupportArtifact)
        XCTAssertTrue(try inspect(architecture: "clip").isSupportArtifact)
    }

    func testFullGLMVersionAndStreamingBoundsComeFromMetadata() throws {
        let url = temporaryURL()
        try makeGGUF(
            architecture: "glm-dsa",
            stringMetadata: ["general.version": "5.3", "general.name": "GLM-5.3"],
            uint32Metadata: [
                "glm-dsa.context_length": 1_048_576,
                "glm-dsa.block_count": 79,
                "glm-dsa.leading_dense_block_count": 3,
                "glm-dsa.expert_count": 256,
                "glm-dsa.nextn_predict_layers": 1
            ]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertEqual(profile.family, .glm53Full)
        XCTAssertEqual(profile.displayName, "GLM 5.3 (full)")
        XCTAssertEqual(profile.contextLength, 1_048_576)
        XCTAssertEqual(profile.eligibleStreamingLayerCount, 75)
        XCTAssertEqual(profile.cacheableExpertCount, 19_200)
        XCTAssertTrue(profile.supportsEmbeddedMTP)
    }

    func testFullGLM52IsDistinguishedFromFullGLM53() throws {
        let url = temporaryURL()
        try makeGGUF(
            architecture: "glm-dsa",
            stringMetadata: ["general.version": "5.2", "general.basename": "GLM-5.2"],
            uint32Metadata: ["glm-dsa.nextn_predict_layers": 0]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertEqual(profile.family, .glm52)
        XCTAssertEqual(profile.displayName, "GLM 5.2 (full)")
        XCTAssertFalse(profile.supportsEmbeddedMTP)
    }

    /// ds4-server batches sessions and MTP together only for Qwen with real
    /// nextn weights; both halves of that gate are load-bearing.
    func testOnlyQwenWithEmbeddedMTPWeightsSupportsBatchedMTP() {
        let qwen = DS4ModelProfile(family: .qwen38, architecture: "qwen4exp", nextnPredictLayers: 1)
        XCTAssertTrue(qwen.supportsBatchedEmbeddedMTP)

        for withoutNextn in [
            DS4ModelProfile(family: .qwen38, architecture: "qwen4exp", nextnPredictLayers: 0),
            DS4ModelProfile.from(architecture: "qwen4exp")
        ] {
            XCTAssertFalse(withoutNextn.supportsBatchedEmbeddedMTP,
                           String(describing: withoutNextn.nextnPredictLayers))
        }

        for architecture in ["glm5-next", "glm-dsa", "deepseek4", "deepseek41"] {
            let profile = DS4ModelProfile(
                family: DS4ModelProfile.from(architecture: architecture).family,
                architecture: architecture,
                nextnPredictLayers: 1
            )
            XCTAssertFalse(profile.supportsBatchedEmbeddedMTP, architecture)
        }
    }

    func testQwenVisionCompatibilityUsesMainMetadata() throws {
        let model = DS4ModelProfile(
            family: .qwen38,
            architecture: "qwen4exp",
            nextnPredictLayers: 1,
            embeddingLength: 4_096
        )
        let visionURL = temporaryURL()
        try makeGGUF(
            architecture: "clip",
            stringMetadata: ["clip.projector_type": "qwen3vl_merger"],
            uint32Metadata: ["clip.vision.projection_dim": 4_096]
        ).write(to: visionURL)
        defer { try? FileManager.default.removeItem(at: visionURL) }
        let vision = GGUFModelInspector.visionProfile(for: visionURL.path, relativeTo: nil)
        XCTAssertTrue(vision.isCompatible(with: model))
    }

    func testQwenRejectsMissingQuantizedAndWrongShapeNGrams() throws {
        let cases: [([UInt64]?, UInt32)] = [
            (nil, 30),
            ([256, 10_000], 0),
            ([256], 30),
            ([255, 10_000], 30),
            ([256, 9_999], 30)
        ]
        for (dimensions, tensorType) in cases {
            let url = temporaryURL()
            try makeGGUF(
                architecture: "qwen4exp",
                uint32Metadata: [
                    "qwen4exp.ple.row_count": 10_000,
                    "qwen4exp.embedding_length_per_layer_input": 256
                ],
                tensorDimensions: dimensions.map { ["per_layer_token_embd.weight": $0] } ?? [:],
                tensorTypes: ["per_layer_token_embd.weight": tensorType]
            ).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let profile = try GGUFModelInspector.profile(at: url.path)
            XCTAssertEqual(profile.hasNativeQwenNGrams, false, "dimensions \(String(describing: dimensions)), type \(tensorType)")
        }
    }

    func testQwenMainGGUFExposesContextMTPAndNativeNGrams() throws {
        let url = temporaryURL()
        try makeGGUF(
            architecture: "qwen4exp",
            uint32Metadata: [
                "qwen4exp.context_length": 262_144,
                "qwen4exp.embedding_length": 4_096,
                "qwen4exp.nextn_predict_layers": 1,
                "qwen4exp.ple.row_count": 10_000,
                "qwen4exp.embedding_length_per_layer_input": 256
            ],
            tensorDimensions: ["per_layer_token_embd.weight": [256, 10_000]],
            tensorTypes: ["per_layer_token_embd.weight": 30]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertEqual(profile.family, .qwen38)
        XCTAssertEqual(profile.contextLength, 262_144)
        XCTAssertTrue(profile.supportsEmbeddedMTP)
        XCTAssertEqual(profile.hasNativeQwenNGrams, true)
        XCTAssertEqual(profile.qwenNGramRowCount, 10_000)
        XCTAssertEqual(profile.qwenNGramRowDimension, 256)
    }

    func testQwenRecordsRoutedExpertTypesAcrossLayers() throws {
        // The Q2 pack's layout: IQ2_XXS gate/up and Q2_K down in the trunk,
        // Q4_K gate/up and MXFP4 down in the MTP layer.
        var dimensions: [String: [UInt64]] = [:]
        var types: [String: UInt32] = [:]
        for (layer, gateUp, down) in [(0, UInt32(16), UInt32(10)), (1, 16, 10), (2, 12, 39)] {
            for (role, type) in [("gate", gateUp), ("up", gateUp), ("down", down)] {
                dimensions["blk.\(layer).ffn_\(role)_exps.weight"] = [256, 128, 8]
                types["blk.\(layer).ffn_\(role)_exps.weight"] = type
            }
        }
        dimensions["blk.0.ffn_gate_shexp.weight"] = [256, 128]
        types["blk.0.ffn_gate_shexp.weight"] = 8
        let url = temporaryURL()
        try makeGGUF(
            architecture: "qwen4exp",
            tensorDimensions: dimensions,
            tensorTypes: types
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertEqual(profile.routedExpertTypes, [10, 12, 16, 39])
    }

    func testRoutedExpertTypesAreNilWithoutExpertsOrOutsideQwen() throws {
        XCTAssertNil(try inspect(architecture: "qwen4exp").routedExpertTypes)

        let url = temporaryURL()
        try makeGGUF(
            architecture: "glm5-next",
            tensorDimensions: ["blk.0.ffn_gate_exps.weight": [256, 128, 8]],
            tensorTypes: ["blk.0.ffn_gate_exps.weight": 12]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(try GGUFModelInspector.profile(at: url.path).routedExpertTypes)
    }

    func testDeepSeek41MainGGUFReadsShapeAndCompleteVisualRouterInventory() throws {
        let url = temporaryURL()
        let biases = (0..<40).map { "blk.\($0).exp_probs_b_vl.bias" }
        try makeGGUF(
            architecture: "deepseek41",
            tensorNames: biases,
            uint32Metadata: [
                // Differs from the 1_048_576 fallback so the read is pinned.
                "deepseek41.max_position_embeddings": 131_072,
                "deepseek41.num_hidden_layers": 40,
                "deepseek41.n_routed_experts": 384,
                "deepseek41.hidden_size": 5_120
            ]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertEqual(profile.family, .deepSeek41)
        XCTAssertEqual(profile.contextLength, 131_072)
        XCTAssertEqual(profile.blockCount, 40)
        XCTAssertEqual(profile.embeddingLength, 5_120)
        XCTAssertEqual(profile.cacheableExpertCount, 15_360)
        XCTAssertTrue(profile.hasVisualRouterBiases)
    }

    func testDeepSeek41ShapeIgnoresLlamaCppKeys() throws {
        let url = temporaryURL()
        let biases = (0..<40).map { "blk.\($0).exp_probs_b_vl.bias" }
        try makeGGUF(
            architecture: "deepseek41",
            tensorNames: biases,
            uint32Metadata: [
                "deepseek41.block_count": 40,
                "deepseek41.expert_count": 384,
                "deepseek41.embedding_length": 5_120
            ]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.profile(at: url.path)
        XCTAssertNil(profile.blockCount)
        XCTAssertNil(profile.cacheableExpertCount)
        XCTAssertNil(profile.embeddingLength)
        XCTAssertFalse(profile.hasVisualRouterBiases)
    }

    func testDeepSeek41VisualRouterInventoryRequiresEveryLayer() throws {
        let url = temporaryURL()
        let biases = (1...40).map { "blk.\($0).exp_probs_b_vl.bias" }
        try makeGGUF(
            architecture: "deepseek41",
            tensorNames: biases,
            uint32Metadata: ["deepseek41.num_hidden_layers": 40]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertFalse(try GGUFModelInspector.profile(at: url.path).hasVisualRouterBiases)
    }

    func testDeepSeek41VisionRequiresPinnedSidecarMetadata() throws {
        let visionURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4-vision",
            stringMetadata: [
                "deepseek4-vision.checkpoint_variant": "v4.1-flash",
                "general.source.revision": "df42c109f1defefcbfcedbe7d905718a12266e40"
            ],
            uint32Metadata: ["deepseek4-vision.projection_length": 5_120]
        ).write(to: visionURL)
        defer { try? FileManager.default.removeItem(at: visionURL) }
        let profile = GGUFModelInspector.visionProfile(for: visionURL.path, relativeTo: nil)
        XCTAssertEqual(profile.kind, .deepSeek41)
        XCTAssertEqual(profile.projectionDimension, 5_120)
        XCTAssertEqual(profile.sourceRevision, "df42c109f1defefcbfcedbe7d905718a12266e40")
        XCTAssertFalse(profile.isCompatible(with: DS4ModelProfile.from(architecture: "deepseek41")))
    }

    func testDeepSeek41VisionPairingFollowsServerRevisionCheck() throws {
        let originalRevision = "df42c109f1defefcbfcedbe7d905718a12266e40"
        let revision1017 = "1bae0e1088993b9b82de08f59de5be5a34e42170"
        let revision1214 = "8108c1f477ea07125394e8be834696f6f9b13cfe"

        func makeV41Model(revision: String?) throws -> DS4ModelProfile {
            let url = temporaryURL()
            defer { try? FileManager.default.removeItem(at: url) }
            let metadata = revision.map { ["general.source.revision": $0] } ?? [:]
            try makeGGUF(
                architecture: "deepseek41",
                stringMetadata: metadata
            ).write(to: url)
            return try GGUFModelInspector.profile(at: url.path)
        }

        func makeV41Vision(revision: String?) throws -> DS4VisionProfile {
            let url = temporaryURL()
            defer { try? FileManager.default.removeItem(at: url) }
            var metadata = ["deepseek4-vision.checkpoint_variant": "v4.1-flash"]
            if let revision { metadata["general.source.revision"] = revision }
            try makeGGUF(
                architecture: "deepseek4-vision",
                stringMetadata: metadata,
                uint32Metadata: ["deepseek4-vision.projection_length": 5_120]
            ).write(to: url)
            return GGUFModelInspector.visionProfile(for: url.path, relativeTo: nil)
        }

        let originalModel = try makeV41Model(revision: originalRevision)
        let model1017 = try makeV41Model(revision: revision1017)
        let model1214 = try makeV41Model(revision: revision1214)
        let unrevisionedModel = try makeV41Model(revision: nil)
        XCTAssertEqual(originalModel.sourceRevision, originalRevision)
        XCTAssertEqual(model1214.sourceRevision, revision1214)
        XCTAssertNil(unrevisionedModel.sourceRevision)

        let originalVision = try makeV41Vision(revision: originalRevision)
        let vision1017 = try makeV41Vision(revision: revision1017)
        let vision1214 = try makeV41Vision(revision: revision1214)
        let unrevisionedVision = try makeV41Vision(revision: nil)
        XCTAssertEqual(vision1017.kind, .deepSeek41)
        XCTAssertEqual(vision1214.kind, .deepSeek41)
        XCTAssertEqual(unrevisionedVision.kind, .incompatible)
        for variant in ["V4.1-FLASH", "v4.1-flash "] {
            let url = temporaryURL()
            defer { try? FileManager.default.removeItem(at: url) }
            try makeGGUF(
                architecture: "deepseek4-vision",
                stringMetadata: [
                    "deepseek4-vision.checkpoint_variant": variant,
                    "general.source.revision": originalRevision
                ],
                uint32Metadata: ["deepseek4-vision.projection_length": 5_120]
            ).write(to: url)
            XCTAssertEqual(
                GGUFModelInspector.visionProfile(for: url.path, relativeTo: nil).kind,
                .incompatible,
                variant
            )
        }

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

        // Current ds4-server pairs vision and language GGUFs by revision.
        XCTAssertTrue(originalVision.isCompatible(with: originalModel, on: currentServer))
        XCTAssertTrue(vision1017.isCompatible(with: model1017, on: currentServer))
        XCTAssertTrue(vision1214.isCompatible(with: model1214, on: currentServer))
        XCTAssertFalse(originalVision.isCompatible(with: model1214, on: currentServer))
        XCTAssertFalse(vision1017.isCompatible(with: model1214, on: currentServer))
        XCTAssertFalse(vision1214.isCompatible(with: originalModel, on: currentServer))
        XCTAssertFalse(originalVision.isCompatible(with: unrevisionedModel, on: currentServer))

        // Older servers check only the encoder and accept the original one
        // with any V4.1 language GGUF.
        XCTAssertTrue(originalVision.isCompatible(with: originalModel, on: olderServer))
        XCTAssertTrue(originalVision.isCompatible(with: model1017, on: olderServer))
        XCTAssertTrue(originalVision.isCompatible(with: model1214, on: olderServer))
        XCTAssertTrue(originalVision.isCompatible(with: unrevisionedModel, on: olderServer))
        XCTAssertFalse(vision1017.isCompatible(with: model1017, on: olderServer))
        XCTAssertFalse(vision1214.isCompatible(with: model1214, on: olderServer))
    }

    func testDeepSeekVisionEncodersRequireTheirProjectionLength() throws {
        let originalModel = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            sourceRevision: DS4Checkpoint.deepSeek41OriginalVisionRevision
        )
        let cases: [(String, String, DS4ModelProfile, [String: UInt32])] = [
            (
                "v4.1-flash", "df42c109f1defefcbfcedbe7d905718a12266e40",
                originalModel,
                ["deepseek4-vision.projection_length": 4_096]
            ),
            (
                "v4.1-flash", "df42c109f1defefcbfcedbe7d905718a12266e40",
                originalModel,
                [:]
            ),
            (
                "vision-exp", "e46e16bf6035c6f317eb2ac7458eb0362926d402",
                DS4ModelProfile(family: .deepSeek, architecture: "deepseek4", isFlashVisionExperimental: true),
                ["deepseek4-vision.projection_length": 5_120]
            ),
            (
                "vision-exp", "e46e16bf6035c6f317eb2ac7458eb0362926d402",
                DS4ModelProfile(family: .deepSeek, architecture: "deepseek4", isFlashVisionExperimental: true),
                [:]
            )
        ]
        for (variant, revision, model, integers) in cases {
            let url = temporaryURL()
            try makeGGUF(
                architecture: "deepseek4-vision",
                stringMetadata: [
                    "deepseek4-vision.checkpoint_variant": variant,
                    "general.source.revision": revision
                ],
                uint32Metadata: integers
            ).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }

            let vision = GGUFModelInspector.visionProfile(for: url.path, relativeTo: nil)
            XCTAssertFalse(vision.isCompatible(with: model), "\(variant) \(integers)")

            var config = ServerConfiguration.Config(visionPath: url.path)
            config.visionEnabled = true
            XCTAssertNotNil(
                config.validationErrors(modelProfile: model, visionProfile: vision)[.visionPath],
                "\(variant) \(integers)"
            )
        }
    }

    func testDeepSeekFlashVisionExperimentalIsDistinguishedFromFlash0731() throws {
        let visionURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4",
            stringMetadata: [
                "deepseek4.checkpoint_variant": "vision-exp",
                "general.source.revision": "e46e16bf6035c6f317eb2ac7458eb0362926d402"
            ],
            boolMetadata: ["deepseek4.vision.sidecar_required": true]
        ).write(to: visionURL)
        defer { try? FileManager.default.removeItem(at: visionURL) }

        let profile = try GGUFModelInspector.profile(at: visionURL.path)
        XCTAssertEqual(profile.family, .deepSeek)
        XCTAssertTrue(profile.isFlashVisionExperimental)
        XCTAssertTrue(profile.supportsVision)
        XCTAssertEqual(profile.displayName, "DeepSeek V4 Flash Vision Experimental")

        let plainURL = temporaryURL()
        try makeGGUF(architecture: "deepseek4").write(to: plainURL)
        defer { try? FileManager.default.removeItem(at: plainURL) }

        let plain = try GGUFModelInspector.profile(at: plainURL.path)
        XCTAssertFalse(plain.isFlashVisionExperimental)
        XCTAssertFalse(plain.supportsVision)
        XCTAssertEqual(plain.displayName, "DeepSeek V4")
    }

    func testDeepSeekFlashVisionExperimentalRequiresPinnedMainMetadata() throws {
        let cases: [(String, String, Bool)] = [
            ("vision-exp", Self.visionExpRevision + " ", true),
            ("vision-exp", Self.visionExpRevision.uppercased(), true),
            ("vision-exp ", Self.visionExpRevision, true),
            ("VISION-EXP", Self.visionExpRevision, true),
            (
                "flash-0731",
                "e46e16bf6035c6f317eb2ac7458eb0362926d402",
                true
            ),
            (
                "vision-exp",
                "0000000000000000000000000000000000000000",
                true
            ),
            (
                "vision-exp",
                "e46e16bf6035c6f317eb2ac7458eb0362926d402",
                false
            )
        ]

        for (variant, revision, sidecarRequired) in cases {
            let url = temporaryURL()
            try makeGGUF(
                architecture: "deepseek4",
                stringMetadata: [
                    "deepseek4.checkpoint_variant": variant,
                    "general.source.revision": revision
                ],
                boolMetadata: ["deepseek4.vision.sidecar_required": sidecarRequired]
            ).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }

            XCTAssertFalse(
                try GGUFModelInspector.profile(at: url.path).isFlashVisionExperimental,
                "\(variant), \(revision), \(sidecarRequired)"
            )
        }
    }

    func testVisionExpEncoderRequiresExactRevisionAndVariant() throws {
        let cases = [
            ("vision-exp", Self.visionExpRevision + " "),
            ("vision-exp", Self.visionExpRevision.uppercased()),
            ("vision-exp ", Self.visionExpRevision),
            ("VISION-EXP", Self.visionExpRevision)
        ]
        for (variant, revision) in cases {
            let url = temporaryURL()
            defer { try? FileManager.default.removeItem(at: url) }
            try makeGGUF(
                architecture: "deepseek4-vision",
                stringMetadata: [
                    "deepseek4-vision.checkpoint_variant": variant,
                    "general.source.revision": revision
                ],
                uint32Metadata: ["deepseek4-vision.projection_length": 4_096]
            ).write(to: url)
            XCTAssertEqual(GGUFModelInspector.visionProfile(for: url.path, relativeTo: nil).kind, .incompatible)
        }
    }

    func testDeepSeekFlashVisionExperimentalEncoderPairing() throws {
        let model = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            isFlashVisionExperimental: true
        )
        let plain = DS4ModelProfile.from(architecture: "deepseek4")

        let visionURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4-vision",
            stringMetadata: [
                "deepseek4-vision.checkpoint_variant": "vision-exp",
                "general.source.revision": "e46e16bf6035c6f317eb2ac7458eb0362926d402"
            ],
            uint32Metadata: ["deepseek4-vision.projection_length": 4_096]
        ).write(to: visionURL)
        defer { try? FileManager.default.removeItem(at: visionURL) }

        let vision = GGUFModelInspector.visionProfile(for: visionURL.path, relativeTo: nil)
        XCTAssertEqual(vision.kind, .deepSeekVision)
        XCTAssertEqual(vision.projectionDimension, 4_096)
        XCTAssertTrue(vision.isCompatible(with: model))
        XCTAssertFalse(vision.isCompatible(with: plain))

        var config = ServerConfiguration.Config(visionPath: visionURL.path)
        config.visionEnabled = true
        XCTAssertNil(config.validationErrors(modelProfile: model, visionProfile: vision)[.visionPath])

        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/vision-exp.gguf",
            resolvedMTPPath: "",
            resolvedVisionPath: visionURL.path,
            modelProfile: model,
            visionProfile: vision
        )
        XCTAssertTrue(args.contains("--vision"))
        XCTAssertTrue(args.contains(visionURL.path))
    }

    private static let visionExpRevision = "e46e16bf6035c6f317eb2ac7458eb0362926d402"
    private static let dsparkTensors = [
        "mtp.0.main_proj.weight",
        "mtp.0.block.weight",
        "mtp.1.block.weight",
        "mtp.2.block.weight",
        "mtp.2.markov_head.markov_w1.weight",
        "mtp.2.confidence_head.proj.weight"
    ]

    func testSupportProfileReadsCheckpointMetadata() throws {
        let taggedURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4-dspark",
            tensorNames: Self.dsparkTensors,
            stringMetadata: [
                "deepseek4.checkpoint_variant": "vision-exp",
                "general.source.revision": Self.visionExpRevision
            ]
        ).write(to: taggedURL)
        defer { try? FileManager.default.removeItem(at: taggedURL) }

        let plainURL = temporaryURL()
        try makeGGUF(architecture: "deepseek4-dspark", tensorNames: Self.dsparkTensors)
            .write(to: plainURL)
        defer { try? FileManager.default.removeItem(at: plainURL) }

        let tagged = try GGUFModelInspector.supportProfile(at: taggedURL.path)
        XCTAssertEqual(tagged.kind, .dspark)
        XCTAssertEqual(tagged.checkpointVariant, "vision-exp")
        XCTAssertEqual(tagged.sourceRevision, Self.visionExpRevision)
        XCTAssertTrue(tagged.isFlashVisionExperimental)

        let plain = try GGUFModelInspector.supportProfile(at: plainURL.path)
        XCTAssertEqual(plain.kind, .dspark)
        XCTAssertNil(plain.checkpointVariant)
        XCTAssertFalse(plain.isFlashVisionExperimental)
    }

    func testV41DSparkProfileLinksArchitectureToItsTargetFamily() throws {
        let v41URL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek41-dspark",
            tensorNames: Self.dsparkTensors,
            stringMetadata: ["dspark.target_architecture": "deepseek41"]
        ).write(to: v41URL)
        defer { try? FileManager.default.removeItem(at: v41URL) }

        let profile = try GGUFModelInspector.supportProfile(at: v41URL.path)
        XCTAssertEqual(profile.kind, .dspark)
        XCTAssertEqual(profile.architecture, "deepseek41-dspark")
        XCTAssertEqual(profile.targetArchitecture, "deepseek41")
        XCTAssertEqual(profile.checkpointName, "DeepSeek V4.1 Flash")
        XCTAssertEqual(
            DS4ModelProfile.from(architecture: "deepseek41-dspark").displayName,
            "DeepSeek V4.1 Flash DSpark support GGUF"
        )
        XCTAssertTrue(profile.isCompatible(with: .from(architecture: "deepseek41")))
        XCTAssertFalse(profile.isCompatible(with: .from(architecture: "deepseek4")))
    }

    func testV41DSparkRequiresBothFamilyMetadataFields() throws {
        let wrongTargetURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek41-dspark",
            tensorNames: Self.dsparkTensors,
            stringMetadata: ["dspark.target_architecture": "deepseek4"]
        ).write(to: wrongTargetURL)
        defer { try? FileManager.default.removeItem(at: wrongTargetURL) }

        let missingTargetURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek41-dspark",
            tensorNames: Self.dsparkTensors
        ).write(to: missingTargetURL)
        defer { try? FileManager.default.removeItem(at: missingTargetURL) }

        let model = DS4ModelProfile.from(architecture: "deepseek41")
        for url in [wrongTargetURL, missingTargetURL] {
            let profile = try GGUFModelInspector.supportProfile(at: url.path)
            XCTAssertEqual(profile.kind, .dspark)
            XCTAssertFalse(profile.isCompatible(with: model), url.lastPathComponent)
            XCTAssertNil(profile.checkpointName, url.lastPathComponent)
        }
    }

    func testLegacyMTPTargetFamilyMustMatchTheMainModel() throws {
        let url = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4_mtp_support",
            tensorNames: [
                "mtp.0.e_proj.weight",
                "mtp.0.h_proj.weight",
                "mtp.0.hc_head_base.weight"
            ],
            stringMetadata: ["dspark.target_architecture": "deepseek41"]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let profile = try GGUFModelInspector.supportProfile(at: url.path)
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        XCTAssertEqual(profile.kind, .legacyMTP)
        XCTAssertEqual(profile.targetArchitecture, "deepseek41")
        XCTAssertNil(profile.checkpointName)
        XCTAssertFalse(profile.isCompatible(with: flash))

        var config = ServerConfiguration.Config()
        config.mtpMode = .external
        XCTAssertEqual(
            config.validationErrors(modelProfile: flash, supportProfile: profile)[.mtpPath],
            "This legacy MTP support GGUF is not built for DeepSeek V4. Choose the Flash 0731 legacy MTP GGUF."
        )
    }

    func testSupportCheckpointMustMatchTheMainModel() {
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        let vision = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            isFlashVisionExperimental: true
        )
        func support(_ kind: DS4SupportKind, variant: String?, revision: String?) -> DS4SupportProfile {
            DS4SupportProfile(
                kind: kind,
                architecture: nil,
                checkpointVariant: variant,
                sourceRevision: revision
            )
        }

        for kind in [DS4SupportKind.dspark, .legacyMTP] {
            let untagged = support(kind, variant: nil, revision: nil)
            let tagged = support(kind, variant: "vision-exp", revision: Self.visionExpRevision)
            let wrongRevision = support(
                kind,
                variant: "vision-exp",
                revision: "0000000000000000000000000000000000000000"
            )
            XCTAssertTrue(untagged.isCompatible(with: flash))
            XCTAssertFalse(untagged.isCompatible(with: vision))
            XCTAssertFalse(tagged.isCompatible(with: flash))
            XCTAssertTrue(tagged.isCompatible(with: vision))
            XCTAssertFalse(wrongRevision.isCompatible(with: vision))
            XCTAssertFalse(wrongRevision.isCompatible(with: flash))
        }
    }

    func testSupportValidationAndCommandEnforceTheCheckpoint() {
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        let vision = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            isFlashVisionExperimental: true
        )
        let flashDSpark = DS4SupportProfile(kind: .dspark, architecture: "deepseek4-dspark")
        let visionDSpark = DS4SupportProfile(
            kind: .dspark,
            architecture: "deepseek4-dspark",
            checkpointVariant: "vision-exp",
            sourceRevision: Self.visionExpRevision
        )
        let visionLegacy = DS4SupportProfile(
            kind: .legacyMTP,
            architecture: "deepseek4_mtp_support",
            checkpointVariant: "vision-exp",
            sourceRevision: Self.visionExpRevision
        )
        let flashLegacy = DS4SupportProfile(kind: .legacyMTP, architecture: "deepseek4_mtp_support")
        let v41 = DS4ModelProfile.from(architecture: "deepseek41")
        let v41DSpark = DS4SupportProfile(
            kind: .dspark,
            architecture: "deepseek41-dspark",
            targetArchitecture: "deepseek41"
        )

        var config = ServerConfiguration.Config()
        config.mtpMode = .dspark
        XCTAssertNil(config.validationErrors(modelProfile: flash, supportProfile: flashDSpark)[.mtpPath])
        XCTAssertNil(config.validationErrors(modelProfile: vision, supportProfile: visionDSpark)[.mtpPath])
        XCTAssertNil(config.validationErrors(modelProfile: v41, supportProfile: v41DSpark)[.mtpPath])
        XCTAssertNotNil(config.validationErrors(modelProfile: vision, supportProfile: flashDSpark)[.mtpPath])
        XCTAssertNotNil(config.validationErrors(modelProfile: flash, supportProfile: visionDSpark)[.mtpPath])
        XCTAssertNotNil(config.validationErrors(modelProfile: v41, supportProfile: flashDSpark)[.mtpPath])
        XCTAssertNotNil(config.validationErrors(modelProfile: flash, supportProfile: v41DSpark)[.mtpPath])

        func arguments(_ model: DS4ModelProfile, _ support: DS4SupportProfile) -> [String] {
            DS4ServerCommand.arguments(
                configuration: config,
                resolvedModelPath: "/tmp/main.gguf",
                resolvedMTPPath: "/tmp/support.gguf",
                modelProfile: model,
                supportProfile: support
            )
        }
        XCTAssertTrue(arguments(vision, visionDSpark).contains("--dspark"))
        XCTAssertTrue(arguments(v41, v41DSpark).contains("--dspark"))
        XCTAssertFalse(arguments(vision, flashDSpark).contains("--mtp-model"))
        XCTAssertFalse(arguments(flash, visionDSpark).contains("--mtp-model"))
        XCTAssertFalse(arguments(v41, flashDSpark).contains("--mtp-model"))
        XCTAssertFalse(arguments(flash, v41DSpark).contains("--mtp-model"))

        config.mtpMode = .external
        XCTAssertNil(config.validationErrors(modelProfile: flash, supportProfile: flashLegacy)[.mtpPath])
        XCTAssertNotNil(config.validationErrors(modelProfile: flash, supportProfile: visionLegacy)[.mtpPath])
        XCTAssertFalse(arguments(flash, visionLegacy).contains("--mtp-model"))
    }

    func testDSparkMismatchMessagesNameTheFileToChoose() {
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        let v41 = DS4ModelProfile.from(architecture: "deepseek41")
        let visionDSpark = DS4SupportProfile(
            kind: .dspark,
            architecture: "deepseek4-dspark",
            checkpointVariant: "vision-exp",
            sourceRevision: Self.visionExpRevision
        )
        let v41DSpark = DS4SupportProfile(
            kind: .dspark,
            architecture: "deepseek41-dspark",
            targetArchitecture: "deepseek41"
        )
        let untargeted = DS4SupportProfile(kind: .dspark, architecture: "deepseek41-dspark")

        var config = ServerConfiguration.Config()
        config.mtpMode = .dspark
        func message(_ model: DS4ModelProfile, _ support: DS4SupportProfile) -> String? {
            config.validationErrors(modelProfile: model, supportProfile: support)[.mtpPath]
        }
        XCTAssertEqual(
            message(flash, visionDSpark),
            "This DSpark support GGUF is built for the DeepSeek V4 Flash Vision Experimental checkpoint. Choose the Flash 0731 DSpark support GGUF."
        )
        XCTAssertEqual(
            message(flash, v41DSpark),
            "This DSpark support GGUF is built for the DeepSeek V4.1 Flash checkpoint. Choose the Flash 0731 DSpark support GGUF."
        )
        XCTAssertEqual(
            message(flash, untargeted),
            "This DSpark support GGUF is not built for DeepSeek V4. Choose the Flash 0731 DSpark support GGUF."
        )
        XCTAssertEqual(
            message(v41, untargeted),
            "This DSpark support GGUF is not built for DeepSeek V4.1 Flash. Choose the DeepSeek V4.1 Flash DSpark support GGUF."
        )
    }

    func testLegacyMTPIsNotOfferedForFlashVisionExperimental() {
        let vision = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            isFlashVisionExperimental: true
        )
        XCTAssertFalse(vision.supportsExternalMTP)
        XCTAssertTrue(vision.supportsDSpark)

        var config = ServerConfiguration.Config()
        config.mtpMode = .external
        XCTAssertNotNil(config.validationErrors(modelProfile: vision)[.mtpMode])
        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/main.gguf",
            resolvedMTPPath: "/tmp/legacy.gguf",
            modelProfile: vision,
            supportProfile: DS4SupportProfile(
                kind: .legacyMTP,
                architecture: "deepseek4_mtp_support",
                checkpointVariant: "vision-exp",
                sourceRevision: Self.visionExpRevision
            )
        )
        XCTAssertFalse(args.contains("--mtp-model"))
    }

    func testV41OffersDSparkButNotLegacyMTP() {
        let model = DS4ModelProfile.from(architecture: "deepseek41")
        XCTAssertTrue(model.supportsDSpark)
        XCTAssertTrue(model.supportsDSparkWithSSDStreaming)
        XCTAssertFalse(model.supportsExternalMTP)
        XCTAssertEqual(
            DS4TuningProfile.defaults(for: model).mtpPath,
            "gguf/DeepSeek-V4.1-Flash-DSpark.gguf"
        )
    }

    private static let pro = DS4ModelProfile(
        family: .deepSeek,
        architecture: "deepseek4",
        blockCount: 61,
        embeddingLength: 7_168
    )

    func testProIsRecognizedByItsShape() throws {
        let url = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4",
            uint32Metadata: [
                "deepseek4.block_count": 61,
                "deepseek4.embedding_length": 7_168
            ]
        ).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let pro = GGUFModelInspector.profile(for: url.path)
        XCTAssertTrue(pro.isPro)
        XCTAssertEqual(pro.displayName, "DeepSeek V4 Pro")

        let flash = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            blockCount: 43,
            embeddingLength: 4_096
        )
        XCTAssertFalse(flash.isPro)
        XCTAssertEqual(flash.displayName, "DeepSeek V4")
        XCTAssertTrue(flash.supportsDSpark)
        XCTAssertTrue(flash.supportsExternalMTP)
    }

    func testProOffersNoSupportFileModes() {
        let pro = Self.pro
        XCTAssertFalse(pro.supportsDSpark)
        XCTAssertFalse(pro.supportsExternalMTP)

        var config = ServerConfiguration.Config()
        func arguments(_ support: DS4SupportProfile) -> [String] {
            DS4ServerCommand.arguments(
                configuration: config,
                resolvedModelPath: "/tmp/pro.gguf",
                resolvedMTPPath: "/tmp/support.gguf",
                modelProfile: pro,
                supportProfile: support
            )
        }

        config.mtpMode = .dspark
        XCTAssertEqual(
            config.validationErrors(modelProfile: pro)[.mtpMode],
            "DSpark has no support GGUF for DeepSeek V4 Pro"
        )
        XCTAssertFalse(arguments(DS4SupportProfile(
            kind: .dspark,
            architecture: "deepseek4-dspark"
        )).contains("--mtp-model"))

        config.mtpMode = .external
        XCTAssertEqual(
            config.validationErrors(modelProfile: pro)[.mtpMode],
            "Legacy MTP has no support GGUF for DeepSeek V4 Pro"
        )
        XCTAssertFalse(arguments(DS4SupportProfile(
            kind: .legacyMTP,
            architecture: "deepseek4_mtp_support"
        )).contains("--mtp-model"))
    }

    func testSelectingProTurnsSavedSupportFileModesOff() {
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        let key = ServerConfiguration.Config.modelKey(
            for: "/tmp/pro.gguf",
            serverPath: config.serverPath
        )

        for mode in [MTPMode.dspark, .external] {
            config.mtpMode = mode
            config.modelProfiles[key] = DS4TuningProfile(configuration: config)
            XCTAssertEqual(
                config.selectingModel(path: "/tmp/pro.gguf", profile: Self.pro).mtpMode,
                .off,
                "\(mode)"
            )
        }
    }

    func testAuxiliaryGGUFsAreRejectedAsMainModels() throws {
        for architecture in [
            "deepseek4_mtp_support", "deepseek4-dspark", "deepseek41-dspark",
            "glm5-next-vision"
        ] {
            var config = ServerConfiguration.Config()
            let profile = try inspect(architecture: architecture)
            let errors = config.validationErrors(modelProfile: profile)
            XCTAssertEqual(
                errors[.modelPath],
                "This is a \(profile.displayName), not a main model. Choose a main model GGUF instead."
            )
            config.modelPath = "/tmp/\(architecture).gguf"
            XCTAssertFalse(config.validationErrors(modelProfile: profile).isEmpty, architecture)
        }
    }

    func testInvalidGGUFIsUnknown() throws {
        let url = temporaryURL()
        try Data([0, 1, 2, 3]).write(to: url)
        XCTAssertEqual(GGUFModelInspector.profile(for: url.path), .unknown)
        try? FileManager.default.removeItem(at: url)
    }

    func testExternalSupportGGUFTypesAreDistinguished() throws {
        let legacyURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4_mtp_support",
            tensorNames: [
                "mtp.0.e_proj.weight",
                "mtp.0.h_proj.weight",
                "mtp.0.hc_head_base.weight"
            ]
        ).write(to: legacyURL)
        defer { try? FileManager.default.removeItem(at: legacyURL) }

        let dsparkURL = temporaryURL()
        try makeGGUF(
            architecture: "deepseek4-dspark",
            tensorNames: [
                "mtp.0.main_proj.weight",
                "mtp.0.block.weight",
                "mtp.1.block.weight",
                "mtp.2.block.weight",
                "mtp.2.markov_head.markov_w1.weight",
                "mtp.2.confidence_head.proj.weight"
            ]
        ).write(to: dsparkURL)
        defer { try? FileManager.default.removeItem(at: dsparkURL) }

        XCTAssertEqual(try GGUFModelInspector.supportProfile(at: legacyURL.path).kind, .legacyMTP)
        XCTAssertEqual(try GGUFModelInspector.supportProfile(at: dsparkURL.path).kind, .dspark)
    }

    func testSupportModesRejectTheOtherSupportGGUFType() throws {
        let legacy = DS4SupportProfile(kind: .legacyMTP, architecture: "deepseek4_mtp_support")
        let dspark = DS4SupportProfile(kind: .dspark, architecture: "deepseek4-dspark")
        let deepSeek = DS4ModelProfile.from(architecture: "deepseek4")

        var config = ServerConfiguration.Config()
        config.mtpMode = .external
        XCTAssertNil(config.validationErrors(modelProfile: deepSeek, supportProfile: legacy)[.mtpPath])
        XCTAssertEqual(
            config.validationErrors(modelProfile: deepSeek, supportProfile: dspark)[.mtpPath],
            "This is a DSpark support GGUF. Select DSpark mode, or choose a legacy MTP support GGUF for Legacy MTP."
        )

        config.mtpMode = .dspark
        XCTAssertNil(config.validationErrors(modelProfile: deepSeek, supportProfile: dspark)[.mtpPath])
        XCTAssertEqual(
            config.validationErrors(modelProfile: deepSeek, supportProfile: legacy)[.mtpPath],
            "This is a legacy MTP support GGUF. Choose a DSpark support GGUF, or select Legacy MTP mode to use this file."
        )
    }

    func testCommandDoesNotEmitFlagsForAMismatchedSupportType() {
        var config = ServerConfiguration.Config()
        config.mtpMode = .dspark
        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/deepseek.gguf",
            resolvedMTPPath: "/tmp/legacy.gguf",
            modelProfile: .from(architecture: "deepseek4"),
            supportProfile: DS4SupportProfile(kind: .legacyMTP, architecture: "deepseek4_mtp_support")
        )
        XCTAssertFalse(args.contains("--mtp-model"))
        XCTAssertFalse(args.contains("--dspark"))
    }

    func testModelSwitchRestoresIndependentTuningProfiles() {
        let deepSeek = DS4ModelProfile.from(architecture: "deepseek4")
        let glm = DS4ModelProfile(
            family: .glm53Flash,
            architecture: "glm5-next",
            nextnPredictLayers: 1
        )
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        config.mtpMode = .external
        config.mtpDraft = 8
        config.mtpPath = "/tmp/deepseek-mtp.gguf"

        config = config.selectingModel(path: "/tmp/glm.gguf", profile: glm)
        XCTAssertEqual(config.mtpMode, .off)
        config.mtpMode = .embedded
        config.mtpTiming = true

        config = config.selectingModel(path: "/tmp/deepseek.gguf", profile: deepSeek)
        XCTAssertEqual(config.mtpMode, .external)
        XCTAssertEqual(config.mtpDraft, 8)
        XCTAssertEqual(config.mtpPath, "/tmp/deepseek-mtp.gguf")

        config = config.selectingModel(path: "/tmp/glm.gguf", profile: glm)
        XCTAssertEqual(config.mtpMode, .embedded)
        XCTAssertTrue(config.mtpTiming)
    }

    func testSelectingModelRepairsIncompatiblePersistedMTPMode() {
        let deepSeek = DS4ModelProfile.from(architecture: "deepseek4")
        let glm = DS4ModelProfile.from(architecture: "glm5-next")
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        config.mtpMode = .external
        config.modelProfiles[ServerConfiguration.Config.modelKey(
            for: "/tmp/glm.gguf",
            serverPath: config.serverPath
        )] =
            DS4TuningProfile(configuration: config)

        let selectedGLM = config.selectingModel(path: "/tmp/glm.gguf", profile: glm)
        XCTAssertEqual(selectedGLM.mtpMode, .off)

        var glmConfig = selectedGLM
        glmConfig.mtpMode = .embedded
        glmConfig.modelProfiles[ServerConfiguration.Config.modelKey(
            for: "/tmp/deepseek.gguf",
            serverPath: glmConfig.serverPath
        )] =
            DS4TuningProfile(configuration: glmConfig)
        let selectedDeepSeek = glmConfig.selectingModel(path: "/tmp/deepseek.gguf", profile: deepSeek)
        XCTAssertEqual(selectedDeepSeek.mtpMode, .off)
    }

    func testSelectingFlashVisionExperimentalRepairsLegacyMTPMode() {
        let vision = DS4ModelProfile(
            family: .deepSeek,
            architecture: "deepseek4",
            isFlashVisionExperimental: true
        )
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        let key = ServerConfiguration.Config.modelKey(
            for: "/tmp/vision.gguf",
            serverPath: config.serverPath
        )

        config.mtpMode = .external
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        XCTAssertEqual(
            config.selectingModel(path: "/tmp/vision.gguf", profile: vision).mtpMode,
            .off
        )

        config.mtpMode = .dspark
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        XCTAssertEqual(
            config.selectingModel(path: "/tmp/vision.gguf", profile: vision).mtpMode,
            .dspark
        )
    }

    func testSelectingV41PreservesDSparkAndRepairsLegacyMode() {
        let model = DS4ModelProfile.from(architecture: "deepseek41")
        let path = "/tmp/deepseek41.gguf"
        let serverPath = "/opt/ds4/ds4-server"
        var config = ServerConfiguration.Config(serverPath: serverPath, modelPath: path)
        let key = ServerConfiguration.Config.modelKey(
            for: path,
            serverPath: config.serverPath
        )

        config.mtpMode = .dspark
        config.mtpPath = DS4TuningProfile.flashDSparkDefaultPath
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        let migrated = config.selectingModel(path: path, profile: model)
        XCTAssertEqual(migrated.mtpMode, .dspark)
        XCTAssertEqual(
            migrated.mtpPath,
            "/opt/ds4/\(DS4TuningProfile.deepSeek41DSparkDefaultPath)"
        )

        config.mtpPath = "/custom/My-V41-DSpark.gguf"
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        let customized = config.selectingModel(path: path, profile: model)
        XCTAssertEqual(customized.mtpPath, "/custom/My-V41-DSpark.gguf")

        config.mtpMode = .external
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        XCTAssertEqual(config.selectingModel(path: path, profile: model).mtpMode, .off)

        config.mtpMode = .off
        config.mtpPath = DS4TuningProfile.flashDSparkDefaultPath
        config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        XCTAssertEqual(
            config.selectingModel(path: path, profile: model).mtpPath,
            DS4TuningProfile.flashDSparkDefaultPath
        )
    }

    func testSwitchingThroughAV41ModelWithDSparkOffLeavesTheDraftUnchanged() {
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        let v41 = DS4ModelProfile.from(architecture: "deepseek41")
        let serverPath = "/opt/ds4/ds4-server"
        let v41Path = "/tmp/deepseek41.gguf"
        var v41Saved = ServerConfiguration.Config(serverPath: serverPath, modelPath: v41Path)
        v41Saved.mtpPath = "/opt/ds4/\(DS4TuningProfile.flashDSparkDefaultPath)"
        var saved = ServerConfiguration.Config(
            serverPath: serverPath,
            modelPath: "/tmp/deepseek4.gguf"
        ).storingCurrentModelProfile()
        let v41Key = ServerConfiguration.Config.modelKey(for: v41Path, serverPath: serverPath)
        saved.modelProfiles[v41Key] = DS4TuningProfile(configuration: v41Saved)

        let there = saved.selectingModel(path: v41Path, profile: v41)
        XCTAssertEqual(there.mtpPath, v41Saved.mtpPath)
        XCTAssertEqual(there.selectingModel(path: saved.modelPath, profile: flash), saved)
    }

    func testV41DSparkPathFollowsTheMode() {
        let v41 = DS4ModelProfile.from(architecture: "deepseek41")
        let flash = DS4ModelProfile.from(architecture: "deepseek4")
        var saved = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/deepseek41.gguf"
        )
        let v41Default = "/opt/ds4/\(DS4TuningProfile.deepSeek41DSparkDefaultPath)"

        for shipped in [
            DS4TuningProfile.flashDSparkDefaultPath,
            "/opt/ds4/\(DS4TuningProfile.flashDSparkDefaultPath)"
        ] {
            saved.mtpPath = shipped
            let on = saved.selectingMTPMode(.dspark, for: v41, saved: saved)
            XCTAssertEqual(on.mtpMode, .dspark)
            XCTAssertEqual(on.mtpPath, v41Default, shipped)
            XCTAssertEqual(on.selectingMTPMode(.off, for: v41, saved: saved), saved, shipped)
            XCTAssertEqual(
                saved.selectingMTPMode(.dspark, for: flash, saved: saved).mtpPath,
                shipped
            )
        }

        var picked = saved.selectingMTPMode(.dspark, for: v41, saved: saved)
        picked.mtpPath = "/custom/My-DSpark.gguf"
        XCTAssertEqual(
            picked.selectingMTPMode(.off, for: v41, saved: saved).mtpPath,
            "/custom/My-DSpark.gguf"
        )

        let applied = saved.selectingMTPMode(.dspark, for: v41, saved: saved)
        XCTAssertEqual(
            applied.selectingMTPMode(.off, for: v41, saved: applied).mtpPath,
            v41Default
        )
    }

    func testRestoringDefaultsAfterChoosingV41DSparkMatchesTheSavedPath() {
        let v41 = DS4ModelProfile.from(architecture: "deepseek41")
        let saved = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "/tmp/deepseek41.gguf"
        ).normalized().restoringTuningDefaults(for: v41)
        XCTAssertEqual(saved.mtpPath, "/opt/ds4/\(DS4TuningProfile.flashDSparkDefaultPath)")

        let on = saved.selectingMTPMode(.dspark, for: v41, saved: saved)
        XCTAssertEqual(on.restoringTuningDefaults(for: v41, saved: saved), saved)
    }

    func testRestoreTuningDefaultsOnlyResetsActiveModelProfile() {
        let deepSeek = DS4ModelProfile.from(architecture: "deepseek4")
        var config = ServerConfiguration.Config(modelPath: "/tmp/deepseek.gguf")
        config.mtpMode = .external
        config.mtpDraft = 8
        config.mtpPath = "/tmp/deepseek-mtp.gguf"
        config = config.selectingModel(path: "/tmp/glm.gguf", profile: DS4ModelProfile.from(architecture: "glm5-next"))
        config.mtpMode = .embedded
        config.mtpTiming = true

        let restored = config.restoringTuningDefaults(for: DS4ModelProfile.from(architecture: "glm5-next"))
        XCTAssertEqual(restored.mtpMode, .off)

        let back = restored.selectingModel(path: "/tmp/deepseek.gguf", profile: deepSeek)
        XCTAssertEqual(back.mtpMode, .external)
        XCTAssertEqual(back.mtpDraft, 8)
    }

    func testRelativeModelKeysUseTheServerDirectory() {
        let first = ServerConfiguration.Config.modelKey(
            for: "gguf/model.gguf",
            serverPath: "/opt/ds4-a/ds4-server"
        )
        let second = ServerConfiguration.Config.modelKey(
            for: "gguf/model.gguf",
            serverPath: "/opt/ds4-b/ds4-server"
        )

        XCTAssertEqual(first, "/opt/ds4-a/gguf/model.gguf")
        XCTAssertEqual(second, "/opt/ds4-b/gguf/model.gguf")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(
            ServerConfiguration.Config.modelKey(
                for: "/models/model.gguf",
                serverPath: "/opt/ds4-a/ds4-server"
            ),
            "/models/model.gguf"
        )
    }

    func testLegacyRelativeProfileIsCopiedToTheCanonicalKey() {
        let relativePath = "legacy/model.gguf"
        let legacyKey = URL(fileURLWithPath: relativePath).standardizedFileURL.path
        var saved = DS4TuningProfile()
        saved.ctxSize = 222_222
        saved.mtpMode = .external

        var config = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: "current.gguf"
        )
        config.modelProfiles[legacyKey] = saved

        let selected = config.selectingModel(
            path: relativePath,
            profile: .from(architecture: "deepseek4")
        )
        let canonicalKey = ServerConfiguration.Config.modelKey(
            for: relativePath,
            serverPath: config.serverPath
        )

        XCTAssertEqual(selected.ctxSize, saved.ctxSize)
        XCTAssertEqual(selected.mtpMode, .external)
        XCTAssertEqual(selected.modelProfiles[canonicalKey], DS4TuningProfile(configuration: selected))
        XCTAssertEqual(selected.modelProfiles[legacyKey], saved)
    }

    /// The layout the open panel resolves away: a model link beside
    /// ds4-server pointing through a linked `gguf` directory.
    private func makeLinkedModelLayout() throws -> (
        root: URL,
        serverPath: String,
        realModel: String
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-model-key-\(UUID().uuidString)")
        let store = root.appendingPathComponent("store")
        let server = root.appendingPathComponent("ds4")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        let model = store.appendingPathComponent("model.gguf")
        try Data().write(to: model)
        try FileManager.default.createSymbolicLink(
            at: server.appendingPathComponent("gguf"),
            withDestinationURL: store
        )
        try FileManager.default.createSymbolicLink(
            at: server.appendingPathComponent("current.gguf"),
            withDestinationURL: server.appendingPathComponent("gguf/model.gguf")
        )
        let realModel = try XCTUnwrap(realpath(model.path, nil).map { real in
            defer { free(real) }
            return String(cString: real)
        })
        return (root, server.appendingPathComponent("ds4-server").path, realModel)
    }

    func testModelKeyFollowsFileAndDirectorySymlinks() throws {
        let layout = try makeLinkedModelLayout()
        defer { try? FileManager.default.removeItem(at: layout.root) }

        for path in ["current.gguf", "gguf/model.gguf", layout.realModel] {
            XCTAssertEqual(
                ServerConfiguration.Config.modelKey(for: path, serverPath: layout.serverPath),
                layout.realModel,
                path
            )
        }
    }

    func testUnresolvableModelKeepsItsSpelledKey() throws {
        let layout = try makeLinkedModelLayout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let directory = DS4ServerCommand.serverDirectory(for: layout.serverPath)

        XCTAssertEqual(
            ServerConfiguration.Config.modelKey(
                for: "gguf/missing.gguf",
                serverPath: layout.serverPath
            ),
            URL(fileURLWithPath: directory)
                .appendingPathComponent("gguf/missing.gguf")
                .standardizedFileURL.path
        )
    }

    func testProfileSavedUnderLinkSpellingIsCopiedToTheResolvedKey() throws {
        let layout = try makeLinkedModelLayout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let directory = DS4ServerCommand.serverDirectory(for: layout.serverPath)
        let spelledKey = URL(fileURLWithPath: directory)
            .appendingPathComponent("current.gguf")
            .standardizedFileURL.path
        var saved = DS4TuningProfile()
        saved.ctxSize = 222_222

        var config = ServerConfiguration.Config(
            serverPath: layout.serverPath,
            modelPath: "/models/other.gguf"
        )
        config.modelProfiles[spelledKey] = saved

        let selected = config.selectingModel(
            path: "current.gguf",
            profile: .from(architecture: "deepseek4")
        )

        XCTAssertEqual(selected.ctxSize, saved.ctxSize)
        XCTAssertEqual(
            selected.modelProfiles[layout.realModel],
            DS4TuningProfile(configuration: selected)
        )
        XCTAssertEqual(selected.modelProfiles[spelledKey], saved)
    }

    func testResolvingProfileKeysMakesALinkProfileReachableFromTheTarget() throws {
        let layout = try makeLinkedModelLayout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let directory = DS4ServerCommand.serverDirectory(for: layout.serverPath)
        let linkKey = URL(fileURLWithPath: directory)
            .appendingPathComponent("current.gguf")
            .standardizedFileURL.path
        var saved = DS4TuningProfile()
        saved.ctxSize = 222_222

        var config = ServerConfiguration.Config(
            serverPath: layout.serverPath,
            modelPath: "/models/other.gguf"
        )
        config.modelProfiles[linkKey] = saved
        config.modelProfiles["/models/missing.gguf"] = DS4TuningProfile()
        let resolved = config.resolvingModelProfileKeys()

        XCTAssertEqual(resolved.modelProfiles[layout.realModel], saved)
        XCTAssertEqual(resolved.modelProfiles[linkKey], saved)
        XCTAssertNotNil(resolved.modelProfiles["/models/missing.gguf"])
        // The open panel returns the target; its profile is the link's.
        let selected = resolved.selectingModel(
            path: layout.realModel,
            profile: .from(architecture: "deepseek4")
        )
        XCTAssertEqual(selected.ctxSize, saved.ctxSize)
    }

    func testResolvingProfileKeysKeepsAnEntryAlreadyUnderTheResolvedKey() throws {
        let layout = try makeLinkedModelLayout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let directory = DS4ServerCommand.serverDirectory(for: layout.serverPath)
        let linkKey = URL(fileURLWithPath: directory)
            .appendingPathComponent("current.gguf")
            .standardizedFileURL.path
        var linked = DS4TuningProfile()
        linked.ctxSize = 111_111
        var target = DS4TuningProfile()
        target.ctxSize = 222_222

        var config = ServerConfiguration.Config(serverPath: layout.serverPath)
        config.modelProfiles[linkKey] = linked
        config.modelProfiles[layout.realModel] = target

        XCTAssertEqual(
            config.resolvingModelProfileKeys().modelProfiles[layout.realModel],
            target
        )
    }

    func testExplicitLoadedKeyPreventsRevertFromOverwritingAnotherProfile() {
        let serverPath = "/opt/ds4/ds4-server"
        let keyA = ServerConfiguration.Config.modelKey(
            for: "a.gguf",
            serverPath: serverPath
        )
        let keyB = ServerConfiguration.Config.modelKey(
            for: "b.gguf",
            serverPath: serverPath
        )
        var profileA = DS4TuningProfile()
        profileA.ctxSize = 111_111
        var profileB = DS4TuningProfile()
        profileB.ctxSize = 222_222

        var reverted = ServerConfiguration.Config(
            serverPath: serverPath,
            modelPath: "a.gguf",
            ctxSize: profileA.ctxSize
        )
        reverted.modelProfiles[keyA] = profileA
        reverted.modelProfiles[keyB] = profileB

        let selectedB = reverted.selectingModel(
            path: "b.gguf",
            profile: .from(architecture: "deepseek4"),
            storingCurrentAs: keyA
        )

        XCTAssertEqual(selectedB.ctxSize, profileB.ctxSize)
        XCTAssertEqual(selectedB.modelProfiles[keyA]?.ctxSize, profileA.ctxSize)
        XCTAssertEqual(selectedB.modelProfiles[keyB]?.ctxSize, profileB.ctxSize)
    }

    func testChangingServerDirectorySwitchesRelativeModelProfile() {
        let firstServer = "/opt/ds4-a/ds4-server"
        let secondServer = "/opt/ds4-b/ds4-server"
        let path = "model.gguf"
        let firstKey = ServerConfiguration.Config.modelKey(for: path, serverPath: firstServer)
        let secondKey = ServerConfiguration.Config.modelKey(for: path, serverPath: secondServer)
        var firstProfile = DS4TuningProfile()
        firstProfile.ctxSize = 111_111
        var secondProfile = DS4TuningProfile()
        secondProfile.ctxSize = 222_222

        var config = ServerConfiguration.Config(
            serverPath: firstServer,
            modelPath: path,
            ctxSize: firstProfile.ctxSize
        )
        config.modelProfiles[firstKey] = firstProfile
        config.modelProfiles[secondKey] = secondProfile

        let selected = config.selectingModel(
            path: path,
            serverPath: secondServer,
            profile: .from(architecture: "deepseek4"),
            storingCurrentAs: firstKey
        )

        XCTAssertEqual(selected.serverPath, secondServer)
        XCTAssertEqual(selected.ctxSize, secondProfile.ctxSize)
        XCTAssertEqual(selected.modelProfiles[firstKey]?.ctxSize, firstProfile.ctxSize)
    }

    func testEmbeddedAndUnknownCommandsDoNotUseExternalMTPShape() {
        var config = ServerConfiguration.Config()
        config.mtpMode = .embedded
        config.mtpTiming = true
        config.mtpExactSampling = true
        config.visionPath = "/tmp/vision.gguf"
        config.visionEnabled = true

        let glmArgs = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/glm.gguf",
            resolvedMTPPath: "/tmp/should-not-appear.gguf",
            resolvedVisionPath: "/tmp/vision.gguf",
            modelProfile: DS4ModelProfile(
                family: .glm53Flash,
                architecture: "glm5-next",
                nextnPredictLayers: 1
            )
        )
        XCTAssertTrue(glmArgs.contains("--mtp"))
        XCTAssertTrue(glmArgs.contains("--mtp-timing"))
        XCTAssertTrue(glmArgs.contains("--mtp-exact-sampling"))
        XCTAssertTrue(glmArgs.contains("--vision"))
        XCTAssertFalse(glmArgs.contains("--mtp-model"))
        XCTAssertFalse(glmArgs.contains("/tmp/should-not-appear.gguf"))

        let unknownArgs = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/unknown.gguf",
            resolvedMTPPath: "/tmp/should-not-appear.gguf",
            modelProfile: .unknown
        )
        XCTAssertFalse(unknownArgs.contains("--mtp"))
        XCTAssertFalse(unknownArgs.contains("--vision"))
    }

    func testQwenWithEmbeddedWeightsDefaultsToAutomaticMTP() {
        let qwen = DS4ModelProfile(
            family: .qwen38,
            architecture: "qwen4exp",
            contextLength: 262_144,
            nextnPredictLayers: 2
        )

        let selected = ServerConfiguration.Config()
            .selectingModel(path: "/tmp/qwen.gguf", profile: qwen)

        XCTAssertEqual(selected.mtpMode, .embedded)
        XCTAssertEqual(selected.qwenMTPDepth, .automatic)

        var customized = selected
        customized.mtpMode = .off
        customized.qwenMTPDepth = .twoDrafts
        let restored = customized.restoringTuningDefaults(for: qwen)
        XCTAssertEqual(restored.mtpMode, .embedded)
        XCTAssertEqual(restored.qwenMTPDepth, .automatic)

        let withoutEmbeddedWeights = DS4ModelProfile(
            family: .qwen38,
            architecture: "qwen4exp",
            contextLength: 262_144
        )
        let unsupported = ServerConfiguration.Config()
            .selectingModel(path: "/tmp/qwen-without-mtp.gguf", profile: withoutEmbeddedWeights)
        XCTAssertEqual(unsupported.mtpMode, .off)
    }

    func testDSparkCommandUsesOnlyDSparkOptions() {
        var config = ServerConfiguration.Config()
        config.mtpMode = .dspark
        config.mtpDraft = 8
        config.mtpMargin = 4
        config.dsparkConfidence = 0.7
        config.mtpExactSampling = true
        config.dsparkStrict = true

        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/deepseek.gguf",
            resolvedMTPPath: "/tmp/dspark.gguf",
            modelProfile: .from(architecture: "deepseek4"),
            supportProfile: DS4SupportProfile(kind: .dspark, architecture: "deepseek4-dspark")
        )
        XCTAssertTrue(args.contains("--mtp-model"))
        XCTAssertTrue(args.contains("--dspark"))
        XCTAssertTrue(args.contains("--dspark-confidence"))
        XCTAssertTrue(args.contains("0.7"))
        XCTAssertTrue(args.contains("--mtp-exact-sampling"))
        XCTAssertTrue(args.contains("--dspark-strict"))
        XCTAssertFalse(args.contains("--mtp-draft"))
        XCTAssertFalse(args.contains("--mtp-margin"))
    }

    func testAutomaticDSparkConfidenceOmitsAnOverride() {
        var config = ServerConfiguration.Config()
        config.mtpMode = .dspark
        config.dsparkConfidence = nil

        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/deepseek.gguf",
            resolvedMTPPath: "/tmp/dspark.gguf",
            modelProfile: .from(architecture: "deepseek4"),
            supportProfile: DS4SupportProfile(
                kind: .dspark,
                architecture: "deepseek4-dspark"
            )
        )

        XCTAssertFalse(args.contains("--dspark-confidence"))
    }

    func testVisionArchitectureIsRecognizedSeparately() throws {
        let url = temporaryURL()
        try makeGGUF(architecture: " GLM5-NEXT-VISION ").write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(GGUFModelInspector.isGLM53VisionEncoder(at: url.path))
    }

    func testVisionPathValidationRejectsNonVisionGGUFs() throws {
        let nonVisionURL = temporaryURL()
        try makeGGUF(architecture: "deepseek4").write(to: nonVisionURL)
        defer { try? FileManager.default.removeItem(at: nonVisionURL) }

        let visionURL = temporaryURL()
        try makeGGUF(architecture: "glm5-next-vision").write(to: visionURL)
        defer { try? FileManager.default.removeItem(at: visionURL) }

        let glm = DS4ModelProfile.from(architecture: "glm5-next")
        var config = ServerConfiguration.Config(visionPath: nonVisionURL.path)
        config.visionEnabled = true
        let invalid = GGUFModelInspector.visionPathIsValid(for: config.visionPath, relativeTo: nil)
        XCTAssertEqual(invalid, false)
        XCTAssertEqual(
            config.validationErrors(modelProfile: glm, visionPathIsValid: invalid)[.visionPath],
            "Choose a compatible GLM 5.3 Flash vision GGUF"
        )

        config.visionPath = visionURL.path
        let valid = GGUFModelInspector.visionPathIsValid(for: config.visionPath, relativeTo: nil)
        XCTAssertEqual(valid, true)
        XCTAssertNil(config.validationErrors(modelProfile: glm, visionPathIsValid: valid)[.visionPath])
    }

    func testEnabledVisionRequiresAPathForSupportedFamilies() {
        var config = ServerConfiguration.Config()
        config.visionEnabled = true

        let glm = DS4ModelProfile.from(architecture: "glm5-next")
        XCTAssertEqual(
            config.validationErrors(modelProfile: glm)[.visionPath],
            "Choose a compatible GLM 5.3 Flash vision GGUF"
        )

        let deepSeek = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            hasVisualRouterBiases: true
        )
        XCTAssertEqual(
            config.validationErrors(modelProfile: deepSeek)[.visionPath],
            "Choose a compatible DeepSeek V4.1 Flash vision GGUF"
        )
    }

    func testDisabledVisionRetainsPathWithoutCommandOrValidationError() throws {
        let nonVisionURL = temporaryURL()
        try makeGGUF(architecture: "deepseek4").write(to: nonVisionURL)
        defer { try? FileManager.default.removeItem(at: nonVisionURL) }

        let glm = DS4ModelProfile.from(architecture: "glm5-next")
        let config = ServerConfiguration.Config(visionPath: nonVisionURL.path)
        let errors = config.validationErrors(
            modelProfile: glm,
            visionPathIsValid: false
        )
        XCTAssertNil(errors[.visionPath])

        let args = DS4ServerCommand.arguments(
            configuration: config,
            resolvedModelPath: "/tmp/glm.gguf",
            resolvedMTPPath: "",
            resolvedVisionPath: nonVisionURL.path,
            modelProfile: glm
        )
        XCTAssertFalse(args.contains("--vision"))
        XCTAssertEqual(config.visionPath, nonVisionURL.path)
        XCTAssertFalse(config.visionEnabled)
    }

    /// An unset path must never resolve to the server directory. `isReadableFile`
    /// returns true for a directory, so without an empty check an absent support
    /// model reports as `.unrecognized` — an unusable GGUF — instead of `.unavailable`.
    func testUnsetPathsAreAbsentRatherThanUnrecognized() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-unset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertTrue(FileManager.default.isReadableFile(atPath: directory.path))

        for unset in ["", "   "] {
            XCTAssertEqual(
                GGUFModelInspector.supportProfile(for: unset, relativeTo: directory.path),
                .unavailable
            )
            XCTAssertEqual(
                GGUFModelInspector.profile(for: unset, relativeTo: directory.path),
                .unknown
            )
            XCTAssertNil(
                GGUFModelInspector.visionPathIsValid(for: unset, relativeTo: directory.path)
            )
        }
    }

    /// Inspection must resolve relative paths against the server directory the
    /// same way the launch arguments do, or Settings would validate a different
    /// file than the one ds4-server opens.
    func testRelativePathsAreInspectedAgainstTheServerDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-relative-\(UUID().uuidString)")
        let nested = directory.appendingPathComponent("gguf")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try makeGGUF(architecture: "glm5-next")
            .write(to: nested.appendingPathComponent("model.gguf"))
        try makeGGUF(architecture: "glm5-next-vision")
            .write(to: nested.appendingPathComponent("vision.gguf"))

        XCTAssertEqual(
            GGUFModelInspector.profile(for: "gguf/model.gguf", relativeTo: directory.path).family,
            .glm53Flash
        )
        XCTAssertEqual(
            GGUFModelInspector.visionPathIsValid(for: "gguf/vision.gguf", relativeTo: directory.path),
            true
        )
        // Without a directory a relative path stays relative and resolves nowhere.
        XCTAssertEqual(
            GGUFModelInspector.profile(for: "gguf/model.gguf", relativeTo: nil).family,
            .unknown
        )
    }

    func testModelInspectionFollowsFileSymlink() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-model-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = directory.appendingPathComponent("model.gguf")
        try makeGGUF(architecture: "glm5-next").write(to: model)
        let link = directory.appendingPathComponent("current.gguf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: model)

        XCTAssertEqual(GGUFModelInspector.profile(for: link.path).family, .glm53Flash)
    }

    func testInitialSetupRequiresExecutableAndMainGGUF() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let server = directory.appendingPathComponent("renamed-server")
        try Data(
            "#!/bin/sh\nprintf 'Usage: ds4-server with future syntax\\n'\n".utf8
        ).write(to: server)
        XCTAssertNotNil(DS4SelectionValidation.serverError(for: server.path))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: server.path
        )
        XCTAssertNil(DS4SelectionValidation.serverError(for: server.path))

        let otherExecutable = directory.appendingPathComponent("ds4-bench")
        try Data(
            "#!/bin/sh\nprintf 'ds4-bench\\nUsage: ds4-bench [options]\\n'\n".utf8
        ).write(to: otherExecutable)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: otherExecutable.path
        )
        XCTAssertEqual(
            DS4SelectionValidation.serverError(for: otherExecutable.path),
            "Choose ds4-server, not another executable."
        )

        let ggufDirectory = directory.appendingPathComponent("gguf", isDirectory: true)
        try FileManager.default.createDirectory(
            at: ggufDirectory,
            withIntermediateDirectories: false
        )
        XCTAssertEqual(
            DS4SelectionValidation.preferredModelDirectory(forServerPath: server.path),
            ggufDirectory
        )

        let mainModel = directory.appendingPathComponent("future.gguf")
        try makeGGUF(architecture: "future-model").write(to: mainModel)
        XCTAssertNil(DS4SelectionValidation.modelError(for: mainModel.path))

        let oldQwenModel = directory.appendingPathComponent("old-qwen.gguf")
        try makeGGUF(
            architecture: "qwen4exp",
            uint32Metadata: [
                "qwen4exp.ple.row_count": 10_000,
                "qwen4exp.embedding_length_per_layer_input": 256,
            ]
        ).write(to: oldQwenModel)
        XCTAssertNil(DS4SelectionValidation.modelError(for: oldQwenModel.path))

        let currentQwenModel = directory.appendingPathComponent("current-qwen.gguf")
        try makeGGUF(
            architecture: "qwen4exp",
            uint32Metadata: [
                "qwen4exp.ple.row_count": 10_000,
                "qwen4exp.embedding_length_per_layer_input": 256,
            ],
            tensorDimensions: ["per_layer_token_embd.weight": [256, 10_000]],
            tensorTypes: ["per_layer_token_embd.weight": 30]
        ).write(to: currentQwenModel)
        XCTAssertNil(DS4SelectionValidation.modelError(for: currentQwenModel.path))

        let supportModel = directory.appendingPathComponent("support.gguf")
        try makeGGUF(architecture: "deepseek4_mtp_support").write(to: supportModel)
        XCTAssertEqual(
            DS4SelectionValidation.modelError(for: supportModel.path),
            "Choose a main model GGUF, not a support GGUF."
        )

        let invalidModel = directory.appendingPathComponent("invalid.gguf")
        try Data("not a GGUF".utf8).write(to: invalidModel)
        XCTAssertEqual(
            DS4SelectionValidation.modelError(for: invalidModel.path),
            "Choose a valid GGUF model file."
        )
    }

    func testQwen435BDetectionAndNativeNGramsFromHeadMetadata() throws {
        let modelURL = temporaryURL()
        try makeGGUF(
            architecture: "qwen4exp",
            uint32Metadata: [
                "qwen4exp.embedding_length": 2_048,
                "qwen4exp.context_length": 1_048_576,
                "qwen4exp.block_count": 40,
                "qwen4exp.expert_count": 256,
                "qwen4exp.nextn_predict_layers": 1,
                "qwen4exp.embedding_length_per_layer_input": 128,
            ],
            uint32ArrayMetadata: [
                "qwen4exp.ple.head_offsets": [0, 10_000],
                "qwen4exp.ple.head_vocab_sizes": [10_000, 15_000],
            ],
            tensorDimensions: [
                "blk.0.ffn_gate_exps.weight": [512, 2_048, 256],
                "per_layer_token_embd.weight": [128, 25_000],
            ],
            tensorTypes: [
                "blk.0.ffn_gate_exps.weight": 12,
                "per_layer_token_embd.weight": 30,
            ]
        ).write(to: modelURL)
        defer { try? FileManager.default.removeItem(at: modelURL) }

        let profile = GGUFModelInspector.profile(for: modelURL.path)
        XCTAssertEqual(profile.family, .qwen435B)
        XCTAssertEqual(profile.displayName, "Qwen4-35B-A3B")
        XCTAssertTrue(profile.isQwen)
        XCTAssertEqual(profile.contextLength, 1_048_576)
        XCTAssertEqual(profile.embeddingLength, 2_048)
        XCTAssertTrue(profile.supportsEmbeddedMTP)
        XCTAssertTrue(profile.supportsBatchedEmbeddedMTP)
        XCTAssertTrue(profile.alwaysUsesExactMTPSampling)
        XCTAssertTrue(profile.supportsVision)
        XCTAssertTrue(profile.supportsManualPrefill)
        XCTAssertTrue(profile.requiresFullPower)
        XCTAssertTrue(profile.fillsSSDExpertCacheOnDemand)
        XCTAssertEqual(profile.qwenNGramRowCount, 25_000)
        XCTAssertEqual(profile.hasNativeQwenNGrams, true)
        XCTAssertEqual(profile.qwenNGramByteCount, 128 * 25_000 * 2)
        XCTAssertEqual(profile.routedExpertTypes, [12])

        let vision2048 = DS4VisionProfile(
            kind: .qwen38,
            architecture: "clip",
            projectionDimension: 2_048
        )
        let vision2560 = DS4VisionProfile(
            kind: .qwen38,
            architecture: "clip",
            projectionDimension: 2_560
        )
        let qwen38 = DS4ModelProfile(
            family: .qwen38,
            architecture: "qwen4exp",
            embeddingLength: 2_560
        )
        XCTAssertTrue(vision2048.isCompatible(with: profile))
        XCTAssertFalse(vision2560.isCompatible(with: profile))
        XCTAssertTrue(vision2560.isCompatible(with: qwen38))
        XCTAssertFalse(vision2048.isCompatible(with: qwen38))
    }

    func testThreePartQwen435BSplitBF16InspectionAndValidation() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-qwen-split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let shard1 = directory.appendingPathComponent("Qwen4-35B-A3B-BF16-00001-of-00003.gguf")
        let shard2 = directory.appendingPathComponent("Qwen4-35B-A3B-BF16-00002-of-00003.gguf")
        let shard3 = directory.appendingPathComponent("Qwen4-35B-A3B-BF16-00003-of-00003.gguf")

        try makeGGUF(
            architecture: "qwen4exp",
            uint16Metadata: ["split.count": 3, "split.no": 0],
            uint32Metadata: [
                "split.tensors.count": 3,
                "qwen4exp.embedding_length": 2_048,
                "qwen4exp.context_length": 1_048_576,
                "qwen4exp.nextn_predict_layers": 1,
                "qwen4exp.embedding_length_per_layer_input": 128,
            ],
            uint32ArrayMetadata: [
                "qwen4exp.ple.head_offsets": [0],
                "qwen4exp.ple.head_vocab_sizes": [25_000],
            ],
            tensorDimensions: ["blk.0.ffn_gate_exps.weight": [512, 2_048, 256]],
            tensorTypes: ["blk.0.ffn_gate_exps.weight": 30]
        ).write(to: shard1)

        try makeGGUF(
            architecture: nil,
            uint16Metadata: ["split.count": 3, "split.no": 1],
            uint32Metadata: ["split.tensors.count": 3],
            tensorDimensions: ["blk.20.ffn_down_exps.weight": [2_048, 512, 256]],
            tensorTypes: ["blk.20.ffn_down_exps.weight": 30]
        ).write(to: shard2)

        try makeGGUF(
            architecture: nil,
            uint16Metadata: ["split.count": 3, "split.no": 2],
            uint32Metadata: ["split.tensors.count": 3],
            tensorDimensions: ["per_layer_token_embd.weight": [128, 25_000]],
            tensorTypes: ["per_layer_token_embd.weight": 30]
        ).write(to: shard3)

        let complete = GGUFModelInspector.profile(for: shard1.path)
        XCTAssertEqual(complete.family, .qwen435B)
        XCTAssertTrue(complete.isSplitQwenModel)
        XCTAssertNil(complete.splitModelError)
        XCTAssertEqual(complete.hasNativeQwenNGrams, true)
        XCTAssertEqual(complete.qwenNGramByteCount, 128 * 25_000 * 2)
        XCTAssertEqual(complete.routedExpertTypes, [30])
        XCTAssertNil(DS4SelectionValidation.modelError(for: shard1.path))

        let streamingTarget = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsQwenNGramsInRAM: true,
            serverSupportsQwen435B: true
        )
        XCTAssertFalse(complete.supportsSSDStreaming(on: streamingTarget))
        var streamingConfig = ServerConfiguration.Config(
            serverPath: "/opt/ds4/ds4-server",
            modelPath: shard1.path
        )
        streamingConfig.ssdStreamingEnabled = true
        XCTAssertTrue(
            streamingConfig.validationErrors(modelProfile: complete, launchTarget: streamingTarget)[.ssdStreamingEnabled]?
                .contains("requires a single-file GGUF") == true
        )
        let splitArgs = DS4ServerCommand.arguments(
            configuration: streamingConfig,
            resolvedModelPath: shard1.path,
            resolvedMTPPath: "",
            modelProfile: complete,
            target: streamingTarget
        )
        XCTAssertFalse(splitArgs.contains("--ssd-streaming"))

        for nonFirst in [shard2, shard3] {
            let error = DS4SelectionValidation.modelError(for: nonFirst.path)
            XCTAssertTrue(error?.contains("-00001-of-00003.gguf") == true, "\(String(describing: error))")
        }

        try FileManager.default.removeItem(at: shard3)
        let incomplete = GGUFModelInspector.profile(for: shard1.path)
        XCTAssertEqual(incomplete.family, .qwen435B)
        XCTAssertTrue(incomplete.splitModelError?.contains("missing sibling shards") == true)
        XCTAssertEqual(DS4SelectionValidation.modelError(for: shard1.path), incomplete.splitModelError)
        let config = ServerConfiguration.Config(serverPath: "/opt/ds4/ds4-server", modelPath: shard1.path)
        XCTAssertEqual(config.validationErrors(modelProfile: incomplete)[.modelPath], incomplete.splitModelError)
    }

    func testQwen435BBF16KeepsTheSmallerContextBelow192GB() throws {
        let gib = UInt64(1_024 * 1_024 * 1_024)
        func profile(expertType: UInt32) -> DS4ModelProfile {
            DS4ModelProfile(
                family: .qwen435B,
                architecture: "qwen4exp",
                contextLength: 1_048_576,
                routedExpertTypes: [expertType]
            )
        }
        func context(_ model: DS4ModelProfile, _ memory: UInt64) -> Int {
            DS4TuningProfile.defaults(for: model, physicalMemoryBytes: memory * gib).ctxSize
        }
        let bf16 = profile(expertType: DS4ModelProfile.bf16TensorType)
        let q4 = profile(expertType: 12)

        XCTAssertEqual(context(bf16, 128), 262_144)
        XCTAssertEqual(context(bf16, 192), 1_048_576)
        XCTAssertEqual(context(bf16, 48), 131_072)
        XCTAssertEqual(context(q4, 128), 1_048_576)

        func warning(_ model: DS4ModelProfile, _ ctxSize: Int, _ memory: UInt64) -> String? {
            model.contextMemoryWarning(ctxSize: ctxSize, physicalMemoryBytes: memory * gib)
        }
        XCTAssertNotNil(warning(bf16, 262_145, 128))
        XCTAssertNotNil(warning(bf16, 1_048_576, 128))
        XCTAssertNil(warning(bf16, 262_144, 128))
        XCTAssertNil(warning(bf16, 1_048_576, 192))
        XCTAssertNil(warning(q4, 1_048_576, 128))

        // Streaming experts from SSD plans 105.5 GiB at 1,048,576 tokens on
        // a 128 GB Mac, so a launch that streams gets no warning.
        func target(streamsBF16: Bool) -> DS4LaunchTarget {
            DS4LaunchTarget(
                gpuIsM4: false,
                serverHasM4QwenDefaults: false,
                serverHasLegacyM4QwenKernels: false,
                serverStreamsQwenExperts: true,
                serverStreamsQwenBF16Experts: streamsBF16
            )
        }
        func streamingWarning(streaming: Bool, streamsBF16: Bool) -> String? {
            bf16.contextMemoryWarning(
                ctxSize: 1_048_576,
                ssdStreamingEnabled: streaming,
                target: target(streamsBF16: streamsBF16),
                physicalMemoryBytes: 128 * gib,
                gpuWorkingSetBytes: UInt64(107.52 * Double(gib))
            )
        }
        XCTAssertNil(streamingWarning(streaming: true, streamsBF16: true))
        // ds4 printed these graph reserves (GiB) for BF16 with SSD streaming.
        for (ctx, chunk, reserve) in [
            (32_768, 2_048, 2.67), (32_768, 8_192, 7.24), (32_768, 32_768, 25.52),
            (262_144, 4_096, 12.11), (262_144, 8_192, 16.91), (1_048_576, 2_048, 33.86),
            (1_048_576, 8_192, 50.06), (1_048_576, 32_768, 114.84), (1_048_576, 65_536, 201.21)
        ] {
            XCTAssertEqual(
                DS4ModelProfile.qwenGraphReserveGiB(ctxSize: ctx, prefillChunk: chunk),
                reserve, accuracy: 0.02, "ctx \(ctx), chunk \(chunk)"
            )
        }
        // A chunk of 0 is ds4's default of 8,192, and a chunk above the context is the context.
        XCTAssertEqual(
            DS4ModelProfile.qwenGraphReserveGiB(ctxSize: 262_144, prefillChunk: 0),
            DS4ModelProfile.qwenGraphReserveGiB(ctxSize: 262_144, prefillChunk: 8_192)
        )
        XCTAssertEqual(
            DS4ModelProfile.qwenGraphReserveGiB(ctxSize: 8_192, prefillChunk: 65_536),
            DS4ModelProfile.qwenGraphReserveGiB(ctxSize: 8_192, prefillChunk: 8_192)
        )
        // ds4 starts only when the fixed memory fits its budget: the smaller
        // of 7/8 of the Mac's memory and Metal's recommended working set.
        func streamingWarning(
            ctxSize: Int, chunk: Int = 0, memory: UInt64, workingSetGiB: Double,
            model: DS4ModelProfile? = nil
        ) -> String? {
            (model ?? bf16).contextMemoryWarning(
                ctxSize: ctxSize,
                prefillChunk: chunk,
                ssdStreamingEnabled: true,
                target: target(streamsBF16: true),
                physicalMemoryBytes: memory * gib,
                gpuWorkingSetBytes: UInt64(workingSetGiB * Double(gib))
            )
        }
        // 128 GB Mac, 107.52 GiB working set: ds4 planned 105.51 GiB at 1M.
        XCTAssertNil(streamingWarning(ctxSize: 1_048_576, memory: 128, workingSetGiB: 107.52))
        // ds4 refused 1M with a 32,768 chunk: it needed 125.25 GiB against 107.52.
        let refused = try XCTUnwrap(streamingWarning(ctxSize: 1_048_576, chunk: 32_768, memory: 128, workingSetGiB: 107.52))
        XCTAssertTrue(refused.contains("about 125 GiB"))
        XCTAssertTrue(refused.contains("about 108 GiB"))
        // A smaller chunk brings a smaller Mac's launch back inside the budget.
        XCTAssertNotNil(streamingWarning(ctxSize: 1_048_576, chunk: 4_096, memory: 64, workingSetGiB: 48))
        XCTAssertNil(streamingWarning(ctxSize: 262_144, chunk: 4_096, memory: 64, workingSetGiB: 48))
        XCTAssertNotNil(streamingWarning(ctxSize: 32_768, chunk: 32_768, memory: 32, workingSetGiB: 21.3))
        XCTAssertNil(streamingWarning(ctxSize: 32_768, chunk: 2_048, memory: 32, workingSetGiB: 21.3))
        // A built-in encoder that the server loads adds 0.84 GiB: 125.25 becomes 126.09.
        let builtInBF16 = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 1_048_576,
            routedExpertTypes: [DS4ModelProfile.bf16TensorType],
            hasBuiltInQwenVision: true
        )
        let builtInTarget = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverStreamsQwenBF16Experts: true,
            serverLoadsBuiltInQwenVision: true
        )
        func builtInWarning(workingSetGiB: Double) -> String? {
            builtInBF16.contextMemoryWarning(
                ctxSize: 1_048_576,
                prefillChunk: 32_768,
                ssdStreamingEnabled: true,
                target: builtInTarget,
                physicalMemoryBytes: 128 * gib,
                gpuWorkingSetBytes: UInt64(workingSetGiB * Double(gib))
            )
        }
        XCTAssertTrue(try XCTUnwrap(builtInWarning(workingSetGiB: 107.52)).contains("about 126 GiB"))
        // 125.25 GiB fits a 125.5 GiB budget; with the encoder it does not.
        XCTAssertNil(streamingWarning(ctxSize: 1_048_576, chunk: 32_768, memory: 160, workingSetGiB: 125.5))
        XCTAssertNotNil(builtInWarning(workingSetGiB: 125.5))
        // Without a Metal device, 7/8 of memory is the budget.
        XCTAssertNil(streamingWarning(ctxSize: 1_048_576, memory: 128, workingSetGiB: 0))
        XCTAssertNotNil(streamingWarning(ctxSize: 1_048_576, memory: 64, workingSetGiB: 0))
        // Only BF16 is checked.
        XCTAssertNil(q4.contextMemoryWarning(
            ctxSize: 1_048_576,
            ssdStreamingEnabled: true,
            target: target(streamsBF16: true),
            physicalMemoryBytes: 32 * gib,
            gpuWorkingSetBytes: 21 * gib
        ))
        XCTAssertTrue(try XCTUnwrap(streamingWarning(streaming: false, streamsBF16: true)).contains("turn on SSD streaming"))
        // A server that cannot stream BF16 neither skips the warning nor offers streaming.
        let older = try XCTUnwrap(streamingWarning(streaming: true, streamsBF16: false))
        XCTAssertFalse(older.contains("SSD"))
    }

    func testQwen435BBuiltInVisionIsReadFromTheTrailingEncoder() throws {
        func profile(trailing: Int, architecture: String = "qwen4exp", split: Bool = false) throws -> DS4ModelProfile {
            var data = makeGGUF(
                architecture: architecture,
                uint32Metadata: [
                    "qwen4exp.embedding_length": 2_048,
                    "qwen4exp.ple.row_count": 10,
                    "qwen4exp.embedding_length_per_layer_input": 4
                ] .merging(split ? ["split.count": 3, "split.no": 0] : [:]) { $1 },
                tensorDimensions: ["per_layer_token_embd.weight": [4, 10]],
                tensorTypes: ["per_layer_token_embd.weight": 30]
            )
            data.append(Data(count: (32 - data.count % 32) % 32)) // tensor data starts aligned
            data.append(Data(count: 4 * 10 * 2)) // the 80-byte n-gram tensor
            data.append(Data(count: trailing))
            let url = temporaryURL()
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            return try GGUFModelInspector.profile(at: url.path)
        }
        // 80 bytes of tensor round up to 96, so the encoder starts 16 bytes later.
        XCTAssertEqual(try profile(trailing: 0).family, .qwen435B)
        XCTAssertFalse(try profile(trailing: 0).hasBuiltInQwenVision)
        XCTAssertFalse(try profile(trailing: 16).hasBuiltInQwenVision)
        XCTAssertTrue(try profile(trailing: 17).hasBuiltInQwenVision)
        XCTAssertTrue(try profile(trailing: 900_000).hasBuiltInQwenVision)
        // ds4 looks for the encoder only in a single-file Qwen4-35B-A3B.
        XCTAssertFalse(try profile(trailing: 900_000, split: true).hasBuiltInQwenVision)
    }

    func testQwen435BTuningDefaultsAdaptToUnifiedMemory() {
        let gib = UInt64(1_024 * 1_024 * 1_024)
        let large = DS4TuningProfile.defaults(for: .qwen435B, physicalMemoryBytes: 128 * gib)
        XCTAssertEqual(large.ctxSize, 1_048_576)
        XCTAssertEqual(large.prefillChunk, 0)
        XCTAssertFalse(large.qwenNGramsInRAM)

        let medium = DS4TuningProfile.defaults(for: .qwen435B, physicalMemoryBytes: 64 * gib)
        XCTAssertEqual(medium.ctxSize, 262_144)
        XCTAssertEqual(medium.prefillChunk, 4_096)

        let small = DS4TuningProfile.defaults(for: .qwen435B, physicalMemoryBytes: 36 * gib)
        XCTAssertEqual(small.ctxSize, 131_072)
        XCTAssertEqual(small.prefillChunk, 2_048)

        let withMTP = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 1_048_576,
            nextnPredictLayers: 1
        )
        XCTAssertEqual(
            DS4TuningProfile.defaults(for: withMTP, physicalMemoryBytes: 64 * gib).mtpMode,
            .embedded
        )
        let withoutMTP = DS4ModelProfile(
            family: .qwen435B,
            architecture: "qwen4exp",
            contextLength: 1_048_576
        )
        XCTAssertEqual(
            DS4TuningProfile.defaults(for: withoutMTP, physicalMemoryBytes: 64 * gib).mtpMode,
            .off
        )
    }

    func testMistral5NanoAndFlashDetectionVisionAndDefaults() throws {
        let nanoURL = temporaryURL()
        let flashURL = temporaryURL()
        let miniURL = temporaryURL()
        let visionNanoURL = temporaryURL()
        let visionFlashURL = temporaryURL()
        defer {
            for url in [nanoURL, flashURL, miniURL, visionNanoURL, visionFlashURL] {
                try? FileManager.default.removeItem(at: url)
            }
        }

        // Nano with embedded vision GGUF on a 64 KiB boundary after the tensor payload.
        var nanoData = makeGGUF(
            architecture: "mistral5",
            stringMetadata: ["mistral5.hybrid_layer_pattern": "MMEMEM*E-"],
            uint32Metadata: [
                "mistral5.embedding_length": 3_072,
                "mistral5.block_count": 44,
                "mistral5.expert_count": 512,
                "mistral5.context_length": 262_144,
                "mistral5.nextn_predict_layers": 1,
                "general.alignment": 32
            ],
            tensorDimensions: ["token_embd.weight": [32, 2]],
            tensorTypes: ["token_embd.weight": 39] // MXFP4: 2 blocks * 17 bytes = 34 bytes
        )
        let dataStart = (nanoData.count + 31) / 32 * 32
        let payloadEnd = dataStart + 34
        let visionOffset = (payloadEnd + 65_535) / 65_536 * 65_536
        nanoData.append(Data(count: visionOffset - nanoData.count))
        nanoData.append(makeGGUF(
            architecture: "mistral5-vision",
            uint32Metadata: ["mistral5.vision.projection_dim": 3_072]
        ))
        try nanoData.write(to: nanoURL)

        let nano = try GGUFModelInspector.profile(at: nanoURL.path)
        XCTAssertEqual(nano.family, .mistral5Nano)
        XCTAssertEqual(nano.displayName, "Mistral 5 Nano")
        XCTAssertEqual(nano.contextLength, 262_144)
        XCTAssertEqual(nano.mistral5MoELayerCount, 3)
        XCTAssertEqual(nano.cacheableExpertCount, 3 * 512)
        XCTAssertTrue(nano.isMistral5)
        XCTAssertTrue(nano.supportsEmbeddedMTP)
        XCTAssertTrue(nano.alwaysUsesExactMTPSampling)
        XCTAssertTrue(nano.supportsVision)
        XCTAssertTrue(nano.hasBuiltInMistral5Vision)
        XCTAssertFalse(nano.usesTrellisExperts)
        XCTAssertTrue(nano.fillsSSDExpertCacheOnDemand)
        XCTAssertTrue(nano.supportsManualPrefill)
        XCTAssertTrue(nano.requiresFullPower)
        XCTAssertFalse(nano.supportsExternalMTP)
        XCTAssertFalse(nano.supportsDSpark)
        XCTAssertFalse(nano.supportsBatchedEmbeddedMTP)

        let builtInServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true
        )
        let externalOnlyServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: false
        )
        XCTAssertTrue(nano.usesBuiltInVision(on: builtInServer))
        XCTAssertFalse(nano.usesBuiltInVision(on: externalOnlyServer))

        // Text-only Flash GGUF (no appended vision GGUF).
        try makeGGUF(
            architecture: "mistral5",
            stringMetadata: ["mistral5.hybrid_layer_pattern": "ME*E"],
            uint32Metadata: [
                "mistral5.embedding_length": 5_632,
                "mistral5.block_count": 56,
                "mistral5.expert_count": 512,
                "mistral5.context_length": 262_144,
                "mistral5.nextn_predict_layers": 1
            ]
        ).write(to: flashURL)
        let flash = try GGUFModelInspector.profile(at: flashURL.path)
        XCTAssertEqual(flash.family, .mistral5Flash)
        XCTAssertEqual(flash.displayName, "Mistral 5 Flash")
        XCTAssertEqual(flash.mistral5MoELayerCount, 2)
        XCTAssertFalse(flash.hasBuiltInMistral5Vision)
        XCTAssertFalse(flash.usesTrellisExperts)
        XCTAssertFalse(flash.usesBuiltInVision(on: builtInServer))

        // Generic/Mini Mistral 5 shape.
        try makeGGUF(
            architecture: "mistral5",
            uint32Metadata: ["mistral5.embedding_length": 128]
        ).write(to: miniURL)
        let mini = try GGUFModelInspector.profile(at: miniURL.path)
        XCTAssertEqual(mini.family, .mistral5)
        XCTAssertEqual(mini.displayName, "Mistral 5")
        XCTAssertFalse(mini.supportsEmbeddedMTP)

        // External mistral5-vision encoder is rejected as a main model and matches by projection_dim.
        try makeGGUF(
            architecture: "mistral5-vision",
            uint32Metadata: ["mistral5.vision.projection_dim": 3_072]
        ).write(to: visionNanoURL)
        try makeGGUF(
            architecture: "mistral5-vision",
            uint32Metadata: ["mistral5.vision.projection_dim": 5_632]
        ).write(to: visionFlashURL)
        let visionAsMain = try GGUFModelInspector.profile(at: visionNanoURL.path)
        XCTAssertTrue(visionAsMain.isSupportArtifact)
        XCTAssertEqual(visionAsMain.displayName, "Mistral 5 vision encoder GGUF")

        let nanoVision = GGUFModelInspector.visionProfile(for: visionNanoURL.path, relativeTo: nil)
        let flashVision = GGUFModelInspector.visionProfile(for: visionFlashURL.path, relativeTo: nil)
        XCTAssertEqual(nanoVision.kind, .mistral5)
        XCTAssertTrue(nanoVision.isCompatible(with: nano))
        XCTAssertFalse(nanoVision.isCompatible(with: flash))
        XCTAssertTrue(flashVision.isCompatible(with: flash))
        XCTAssertFalse(flashVision.isCompatible(with: nano))

        // Defaults and memory warnings.
        let gib: UInt64 = 1_024 * 1_024 * 1_024
        let nano128Defaults = DS4TuningProfile.defaults(for: nano, physicalMemoryBytes: 128 * gib)
        XCTAssertEqual(nano128Defaults.mtpMode, .embedded)
        XCTAssertEqual(nano128Defaults.ctxSize, 262_144)
        XCTAssertFalse(nano128Defaults.ssdStreamingEnabled)

        var bigFlash = flash
        bigFlash.modelFileSizeBytes = 226 * gib
        XCTAssertTrue(DS4TuningProfile.defaults(for: bigFlash, physicalMemoryBytes: 128 * gib).ssdStreamingEnabled)
        XCTAssertTrue(DS4TuningProfile.defaults(for: bigFlash, physicalMemoryBytes: 192 * gib).ssdStreamingEnabled)
        XCTAssertFalse(DS4TuningProfile.defaults(for: bigFlash, physicalMemoryBytes: 512 * gib).ssdStreamingEnabled)
        XCTAssertTrue(DS4TuningProfile.defaults(for: bigFlash, physicalMemoryBytes: 256 * gib).ssdStreamingEnabled)

        // The GPU's share of a 192 GiB Mac leaves too little beside 147 GiB.
        var balancedFlash = flash
        balancedFlash.modelFileSizeBytes = 147 * gib
        XCTAssertTrue(DS4TuningProfile.defaults(for: balancedFlash, physicalMemoryBytes: 192 * gib).ssdStreamingEnabled)
        XCTAssertFalse(DS4TuningProfile.defaults(for: balancedFlash, physicalMemoryBytes: 256 * gib).ssdStreamingEnabled)
        var twoBitFlash = flash
        twoBitFlash.modelFileSizeBytes = 134 * gib
        XCTAssertFalse(DS4TuningProfile.defaults(for: twoBitFlash, physicalMemoryBytes: 192 * gib).ssdStreamingEnabled)

        XCTAssertNotNil(bigFlash.residentMemoryWarning(
            ssdStreamingEnabled: false,
            target: builtInServer,
            physicalMemoryBytes: 128 * gib
        ))
        XCTAssertNil(bigFlash.residentMemoryWarning(
            ssdStreamingEnabled: true,
            target: builtInServer,
            physicalMemoryBytes: 128 * gib
        ))
    }

    func testTrellisMistral5BuiltInVisionAndDeepSeek41Detection() throws {
        let mistralURL = temporaryURL()
        let deepSeekURL = temporaryURL()
        defer {
            for url in [mistralURL, deepSeekURL] {
                try? FileManager.default.removeItem(at: url)
            }
        }

        // TQ2 (type 128): 2 blocks * 66 bytes = 132 bytes.
        // TQ2_5 (type 129): 1024 blocks * 84 bytes = 86,016 bytes (crosses 64 KiB boundary).
        var mistralData = makeGGUF(
            architecture: "mistral5",
            stringMetadata: ["mistral5.hybrid_layer_pattern": "ME"],
            uint32Metadata: [
                "mistral5.embedding_length": 3_072,
                "mistral5.block_count": 44,
                "mistral5.expert_count": 512,
                "mistral5.context_length": 262_144,
                "mistral5.nextn_predict_layers": 1,
                "general.alignment": 32
            ],
            tensorDimensions: [
                "blk.0.ffn_up_exps.weight": [256, 2],
                "blk.0.ffn_down_exps.weight": [256, 1_024]
            ],
            tensorTypes: [
                "blk.0.ffn_up_exps.weight": 128,
                "blk.0.ffn_down_exps.weight": 129
            ]
        )
        let dataStart = (mistralData.count + 31) / 32 * 32
        let payloadEnd = dataStart + 86_016
        let visionOffset = (payloadEnd + 65_535) / 65_536 * 65_536
        mistralData.append(Data(count: visionOffset - mistralData.count))
        mistralData.append(makeGGUF(
            architecture: "mistral5-vision",
            uint32Metadata: ["mistral5.vision.projection_dim": 3_072]
        ))
        try mistralData.write(to: mistralURL)

        let builtInServer = DS4LaunchTarget(
            gpuIsM4: false,
            serverHasM4QwenDefaults: false,
            serverHasLegacyM4QwenKernels: false,
            serverStreamsQwenExperts: true,
            serverSupportsMistral5: true,
            serverLoadsBuiltInMistral5Vision: true,
            serverSupportsTrellis: true
        )
        let nanoTQ2 = try GGUFModelInspector.profile(at: mistralURL.path)
        XCTAssertEqual(nanoTQ2.family, .mistral5Nano)
        XCTAssertTrue(nanoTQ2.hasBuiltInMistral5Vision)
        XCTAssertTrue(nanoTQ2.usesTrellisExperts)
        XCTAssertTrue(nanoTQ2.usesBuiltInVision(on: builtInServer))

        try makeGGUF(
            architecture: "deepseek41",
            tensorDimensions: [
                "blk.0.ffn_gate_exps.weight": [256, 2],
                "blk.0.ffn_down_exps.weight": [256, 2]
            ],
            tensorTypes: [
                "blk.0.ffn_gate_exps.weight": 128,
                "blk.0.ffn_down_exps.weight": 129
            ]
        ).write(to: deepSeekURL)
        let ds41TQ2 = try GGUFModelInspector.profile(at: deepSeekURL.path)
        XCTAssertEqual(ds41TQ2.family, .deepSeek41)
        XCTAssertTrue(ds41TQ2.usesTrellisExperts)
    }

    func testDeepSeek41EngramTablesDoNotCountAsResidentWeights() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try makeGGUF(
            architecture: "deepseek41",
            tensorDimensions: [
                "blk.1.engram_embd.weight": [264, 1_000],
                "blk.14.engram_embd.weight": [264, 2_000],
                "blk.0.ffn_down_exps.weight": [256, 2]
            ],
            tensorTypes: [
                "blk.1.engram_embd.weight": 24,
                "blk.14.engram_embd.weight": 24,
                "blk.0.ffn_down_exps.weight": 129
            ]
        ).write(to: url)
        XCTAssertEqual(try GGUFModelInspector.profile(at: url.path).diskOnlyByteCount, 264 * 3_000)
    }

    func testDeepSeek41StreamsFromSSDWhenWeightsDoNotFit() {
        let gib: UInt64 = 1_024 * 1_024 * 1_024
        // The released TQ2 file: 341 GiB, of which 189 GiB are Engram tables.
        let twoBit = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            modelFileSizeBytes: 341 * gib,
            diskOnlyByteCount: 189 * gib
        )
        let mxfp4 = DS4ModelProfile(
            family: .deepSeek41,
            architecture: "deepseek41",
            modelFileSizeBytes: 467 * gib,
            diskOnlyByteCount: 189 * gib
        )
        func streams(_ model: DS4ModelProfile, _ memoryGiB: UInt64) -> Bool {
            DS4TuningProfile.defaults(for: model, physicalMemoryBytes: memoryGiB * gib).ssdStreamingEnabled
        }
        XCTAssertTrue(streams(twoBit, 128))
        XCTAssertTrue(streams(twoBit, 192))
        XCTAssertFalse(streams(twoBit, 256))
        XCTAssertTrue(DS4TuningProfile.defaults(for: .deepSeek41, physicalMemoryBytes: 192 * gib).ssdStreamingEnabled)
        XCTAssertFalse(DS4TuningProfile.defaults(for: .deepSeek41, physicalMemoryBytes: 256 * gib).ssdStreamingEnabled)
        XCTAssertTrue(streams(mxfp4, 256))
        XCTAssertFalse(streams(mxfp4, 512))

        func warning(_ streaming: Bool, _ memoryGiB: UInt64) -> String? {
            twoBit.residentMemoryWarning(
                ssdStreamingEnabled: streaming,
                target: .unknown,
                physicalMemoryBytes: memoryGiB * gib
            )
        }
        XCTAssertEqual(
            warning(false, 128),
            "DeepSeek V4.1 Flash needs about 152 GiB for its weights alone, too much for " +
                "this Mac's memory once context is added. Turn on SSD streaming on the Performance pane."
        )
        XCTAssertEqual(warning(false, 192), warning(false, 128))
        XCTAssertNil(warning(true, 128))
        XCTAssertNil(warning(false, 256))
    }

    private func inspect(architecture: String) throws -> DS4ModelProfile {
        let url = temporaryURL()
        try makeGGUF(architecture: architecture).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return GGUFModelInspector.profile(for: url.path)
    }

    private func makeGGUF(
        architecture: String?,
        tensorNames: [String] = [],
        stringMetadata: [String: String] = [:],
        uint16Metadata: [String: UInt16] = [:],
        uint32Metadata: [String: UInt32] = [:],
        uint32ArrayMetadata: [String: [UInt32]] = [:],
        boolMetadata: [String: Bool] = [:],
        tensorDimensions: [String: [UInt64]] = [:],
        tensorTypes: [String: UInt32] = [:]
    ) -> Data {
        var data = Data([0x47, 0x47, 0x55, 0x46]) // GGUF
        append(UInt32(3), to: &data)
        append(UInt64(tensorNames.count + tensorDimensions.count), to: &data)
        let archCount = architecture == nil ? 0 : 1
        append(
            UInt64(
                archCount + stringMetadata.count + uint16Metadata.count +
                    uint32Metadata.count + uint32ArrayMetadata.count + boolMetadata.count
            ),
            to: &data
        )
        if let architecture {
            append(utf8: "general.architecture", to: &data)
            append(UInt32(8), to: &data) // GGUF_TYPE_STRING
            append(utf8: architecture, to: &data)
        }
        for (key, value) in stringMetadata {
            append(utf8: key, to: &data)
            append(UInt32(8), to: &data)
            append(utf8: value, to: &data)
        }
        for (key, value) in uint16Metadata {
            append(utf8: key, to: &data)
            append(UInt32(2), to: &data) // GGUF_TYPE_UINT16
            data.append(contentsOf: withUnsafeBytes(of: value.littleEndian, Array.init))
        }
        for (key, value) in uint32Metadata {
            append(utf8: key, to: &data)
            append(UInt32(4), to: &data)
            append(value, to: &data)
        }
        for (key, values) in uint32ArrayMetadata {
            append(utf8: key, to: &data)
            append(UInt32(9), to: &data) // GGUF_TYPE_ARRAY
            append(UInt32(4), to: &data) // GGUF_TYPE_UINT32
            append(UInt64(values.count), to: &data)
            for value in values { append(value, to: &data) }
        }
        for (key, value) in boolMetadata {
            append(utf8: key, to: &data)
            append(UInt32(7), to: &data) // GGUF_TYPE_BOOL
            data.append(value ? 1 : 0)
        }
        for name in tensorNames {
            append(utf8: name, to: &data)
            append(UInt32(0), to: &data) // dimensions
            append(UInt32(0), to: &data) // tensor type
            append(UInt64(0), to: &data) // data offset
        }
        for (name, dimensions) in tensorDimensions {
            append(utf8: name, to: &data)
            append(UInt32(dimensions.count), to: &data)
            for dimension in dimensions { append(dimension, to: &data) }
            append(tensorTypes[name] ?? UInt32(0), to: &data)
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

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("dsmenubar-\(UUID().uuidString).gguf")
    }
}
