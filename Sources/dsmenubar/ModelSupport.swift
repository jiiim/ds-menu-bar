// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Foundation
import Metal

// MARK: - Model profiles

/// Model families understood by the current ds4-server branch. This is kept
/// separate from the UI so adding another architecture does not require
/// changing persistence or command construction.
enum DS4ModelFamily: String, Codable, Equatable {
    case deepSeek
    case deepSeek41
    case qwen38
    case qwen435B
    case glm52
    case glm53Full
    case glm53Flash
    case glm5Full
    case mistral5Nano
    case mistral5Flash
    case mistral5
    case supportModel
    case unknown
}

/// Checkpoint identities ds4 pins in GGUF metadata. Main models, encoders and
/// support files must agree on them.
enum DS4Checkpoint {
    /// Source revision of the original DeepSeek V4.1 Flash release. Older
    /// ds4-server builds pin every V4.1 vision sidecar to it.
    static let deepSeek41OriginalVisionRevision = "df42c109f1defefcbfcedbe7d905718a12266e40"
    static let flashVisionExperimentalRevision = "e46e16bf6035c6f317eb2ac7458eb0362926d402"
    static let flashVisionExperimentalVariant = "vision-exp"
    /// `deepseek4-vision.projection_length` ds4 requires of each encoder: the
    /// language model's embedding width.
    static let deepSeek41VisionProjection = 5_120
    static let flashVisionExperimentalProjection = 4_096
}

struct DS4ModelProfile: Equatable {
    let family: DS4ModelFamily
    let architecture: String?
    var contextLength: Int?
    var blockCount: Int?
    var expertCount: Int?
    var leadingDenseBlockCount: Int?
    var nextnPredictLayers: Int?
    var embeddingLength: Int?
    var qwenNGramRowCount: Int?
    var qwenNGramRowDimension: Int?
    /// Exact byte size of `per_layer_token_embd.weight` when native BF16
    /// n-grams are detected.
    var qwenNGramByteCount: UInt64?
    /// Nil when a profile was created without inspecting a GGUF. Inspected
    /// Qwen files are true only when they contain ds4's required BF16 table.
    var hasNativeQwenNGrams: Bool?
    var hasVisualRouterBiases: Bool
    /// GGML types of the routed-expert gate, up, and down tensors across all
    /// layers. Read for Qwen only; nil when no GGUF was inspected or it has no
    /// routed experts.
    var routedExpertTypes: Set<UInt32>?
    /// True only for the main DeepSeek V4 Flash Vision Experimental GGUF.
    /// Plain DeepSeek V4 uses the same architecture string, so this is read
    /// from the checkpoint variant metadata instead.
    var isFlashVisionExperimental: Bool
    /// True when the selected Qwen model is loaded from a three-part split
    /// GGUF. ds4 refuses routed-expert SSD streaming on split GGUFs.
    var isSplitQwenModel: Bool
    /// Non-nil when a split GGUF selection cannot be opened by ds4 (for
    /// example, selecting shard 2 or 3, or missing sibling shards of a
    /// three-part Qwen BF16 GGUF).
    var splitModelError: String?
    /// True when a single-file Qwen4-35B-A3B GGUF carries its vision encoder
    /// after the n-gram table, as the current ds4 downloads do.
    var hasBuiltInQwenVision: Bool
    /// `general.source.revision` of an inspected DeepSeek V4.1 Flash GGUF,
    /// nil when the key is missing. Servers that pair V4.1 vision sidecars by
    /// checkpoint require the encoder to carry the same revision.
    var sourceRevision: String?
    /// Number of routed MoE blocks parsed from `mistral5.hybrid_layer_pattern`.
    var mistral5MoELayerCount: Int?
    /// True when a Mistral 5 GGUF carries its BF16 vision encoder on a 64 KiB
    /// boundary after the language model tensors.
    var hasBuiltInMistral5Vision: Bool
    /// True when an inspected GGUF uses DwarfStar's private two-bit trellis
    /// (`TQ2` / `TQ2_5`) tensor types, which older ds4-server builds reject.
    var usesTrellisExperts: Bool
    /// Total file size in bytes when read from an inspected GGUF.
    var modelFileSizeBytes: UInt64?
    /// Bytes of the file that ds4 reads from disk and never holds in memory:
    /// the DeepSeek V4.1 Engram tables.
    var diskOnlyByteCount: UInt64

    init(
        family: DS4ModelFamily,
        architecture: String?,
        contextLength: Int? = nil,
        blockCount: Int? = nil,
        expertCount: Int? = nil,
        leadingDenseBlockCount: Int? = nil,
        nextnPredictLayers: Int? = nil,
        embeddingLength: Int? = nil,
        qwenNGramRowCount: Int? = nil,
        qwenNGramRowDimension: Int? = nil,
        qwenNGramByteCount: UInt64? = nil,
        hasNativeQwenNGrams: Bool? = nil,
        hasVisualRouterBiases: Bool = false,
        routedExpertTypes: Set<UInt32>? = nil,
        isFlashVisionExperimental: Bool = false,
        isSplitQwenModel: Bool = false,
        splitModelError: String? = nil,
        hasBuiltInQwenVision: Bool = false,
        sourceRevision: String? = nil,
        mistral5MoELayerCount: Int? = nil,
        hasBuiltInMistral5Vision: Bool = false,
        usesTrellisExperts: Bool = false,
        modelFileSizeBytes: UInt64? = nil,
        diskOnlyByteCount: UInt64 = 0
    ) {
        self.family = family
        self.architecture = architecture
        self.contextLength = contextLength
        self.blockCount = blockCount
        self.expertCount = expertCount
        self.leadingDenseBlockCount = leadingDenseBlockCount
        self.nextnPredictLayers = nextnPredictLayers
        self.embeddingLength = embeddingLength
        self.qwenNGramRowCount = qwenNGramRowCount
        self.qwenNGramRowDimension = qwenNGramRowDimension
        self.qwenNGramByteCount = qwenNGramByteCount
        self.hasNativeQwenNGrams = hasNativeQwenNGrams
        self.hasVisualRouterBiases = hasVisualRouterBiases
        self.routedExpertTypes = routedExpertTypes
        self.isFlashVisionExperimental = isFlashVisionExperimental
        self.isSplitQwenModel = isSplitQwenModel
        self.hasBuiltInQwenVision = hasBuiltInQwenVision
        self.splitModelError = splitModelError
        self.sourceRevision = sourceRevision
        self.mistral5MoELayerCount = mistral5MoELayerCount
        self.hasBuiltInMistral5Vision = hasBuiltInMistral5Vision
        self.usesTrellisExperts = usesTrellisExperts
        self.modelFileSizeBytes = modelFileSizeBytes
        self.diskOnlyByteCount = diskOnlyByteCount
    }

    var displayName: String {
        switch family {
        case .deepSeek:
            if isFlashVisionExperimental { return "DeepSeek V4 Flash Vision Experimental" }
            return isPro ? "DeepSeek V4 Pro" : "DeepSeek V4"
        case .deepSeek41: return "DeepSeek V4.1 Flash"
        case .qwen38: return "Qwen3.8 Flash Next"
        case .qwen435B: return "Qwen4-35B-A3B"
        case .glm52: return "GLM 5.2 (full)"
        case .glm53Full: return "GLM 5.3 (full)"
        case .glm53Flash: return "GLM 5.3 Flash"
        case .glm5Full: return "GLM 5.x (full)"
        case .mistral5Nano: return "Mistral 5 Nano"
        case .mistral5Flash: return "Mistral 5 Flash"
        case .mistral5: return "Mistral 5"
        case .supportModel:
            switch architecture {
            case "deepseek4_mtp_support": return "DeepSeek legacy MTP support GGUF"
            case "deepseek4-dspark": return "DeepSeek DSpark support GGUF"
            case "deepseek41-dspark": return "DeepSeek V4.1 Flash DSpark support GGUF"
            case "glm5-next-vision": return "GLM 5.3 Flash vision encoder GGUF"
            case "deepseek4-vision": return "DeepSeek vision encoder GGUF"
            case "mistral5-vision": return "Mistral 5 vision encoder GGUF"
            case "clip": return "Vision projector GGUF"
            default: return "Support GGUF (not a main model)"
            }
        case .unknown: return "Unknown model"
        }
    }

    var isQwen: Bool { family == .qwen38 || family == .qwen435B }
    var isMistral5: Bool {
        family == .mistral5Nano || family == .mistral5Flash || family == .mistral5
    }
    /// True when the routed experts are unquantized BF16.
    var hasBF16Experts: Bool {
        routedExpertTypes?.contains(Self.bf16TensorType) == true
    }

    var supportsEmbeddedMTP: Bool {
        switch family {
        case .qwen38, .qwen435B:
            return (nextnPredictLayers ?? 0) > 0
        case .glm52, .glm53Full, .glm53Flash, .glm5Full:
            return (nextnPredictLayers ?? 0) > 0
        case .mistral5Nano, .mistral5Flash, .mistral5:
            return (nextnPredictLayers ?? 0) > 0
        default:
            return false
        }
    }
    /// Qwen4-35B-A3B and Mistral 5 always use exact target-distribution
    /// sampling whenever `--mtp` is enabled.
    var alwaysUsesExactMTPSampling: Bool {
        (family == .qwen435B || isMistral5) && supportsEmbeddedMTP
    }
    /// True for DeepSeek V4 Pro. ds4 selects Pro by its shape: 61 layers and
    /// an embedding width of 7168, against 43 and 4096 for Flash.
    var isPro: Bool {
        family == .deepSeek &&
            blockCount == Self.proBlockCount &&
            embeddingLength == Self.proEmbeddingLength
    }
    /// ds4 accepts a support GGUF only when its checkpoint matches the main
    /// model. The only Vision Experimental support file published is DSpark,
    /// so Legacy MTP is not offered for that checkpoint. Pro has no published
    /// support file of either kind, so it is offered neither.
    var supportsExternalMTP: Bool {
        family == .deepSeek && !isFlashVisionExperimental && !isPro
    }
    var supportsDSpark: Bool { (family == .deepSeek && !isPro) || family == .deepSeek41 }
    /// DSpark supports SSD streaming for V4.1 only. Earlier V4 DSpark
    /// implementations require resident target weights.
    var supportsDSparkWithSSDStreaming: Bool { family == .deepSeek41 }
    var supportsBatchedEmbeddedMTP: Bool {
        isQwen && supportsEmbeddedMTP
    }
    var supportsVision: Bool {
        family == .glm53Flash || family == .deepSeek41 || isQwen || isMistral5 ||
            isFlashVisionExperimental
    }
    /// Qwen streams routed experts from a single-file GGUF, on ds4-server
    /// builds that have it. BF16 experts need a later build still. ds4
    /// refuses `--ssd-streaming` for split GGUFs.
    func supportsSSDStreaming(on target: DS4LaunchTarget) -> Bool {
        if isSplitQwenModel { return false }
        guard isQwen else { return true }
        return target.serverStreamsQwenExperts &&
            (!hasBF16Experts || target.serverStreamsQwenBF16Experts)
    }
    /// A Qwen4-35B-A3B or Mistral 5 GGUF with its own vision encoder, on a
    /// ds4-server that loads it. No `--vision` file is chosen or passed.
    func usesBuiltInVision(on target: DS4LaunchTarget) -> Bool {
        (family == .qwen435B && hasBuiltInQwenVision && target.serverLoadsBuiltInQwenVision) ||
            (isMistral5 && hasBuiltInMistral5Vision && target.serverLoadsBuiltInMistral5Vision)
    }
    /// Qwen can preload native BF16 n-grams into host RAM only when the
    /// selected ds4-server accepts `--ngrams-in-ram` and the GGUF includes
    /// native BF16 n-grams.
    func supportsQwenNGramsInRAM(on target: DS4LaunchTarget) -> Bool {
        isQwen && hasNativeQwenNGrams != false && target.serverSupportsQwenNGramsInRAM
    }
    /// A warning when the selected model (or a Qwen model's preloaded BF16
    /// n-gram table) cannot fit comfortably resident in this Mac's unified
    /// memory.
    func residentMemoryWarning(
        ssdStreamingEnabled: Bool,
        qwenNGramsInRAM: Bool = false,
        target: DS4LaunchTarget,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> String? {
        let memoryGiB = physicalMemoryBytes / (1_024 * 1_024 * 1_024)
        let streaming = ssdStreamingEnabled && supportsSSDStreaming(on: target)
        let preloadingNGrams = qwenNGramsInRAM && supportsQwenNGramsInRAM(on: target)

        switch family {
        case .qwen38:
            let isQ4OrHigher: Bool
            if let types = routedExpertTypes, !types.isEmpty {
                isQ4OrHigher = types.isDisjoint(with: DS4M4QwenTuning.ExpertType.lowBit)
            } else {
                isQ4OrHigher = false
            }
            if !streaming && memoryGiB < 96 && isQ4OrHigher {
                let summary = "\(displayName) Q4 needs about 70 GiB for its weights alone, too much for this Mac's memory once context is added."
                return target.serverStreamsQwenExperts
                    ? "\(summary) Turn on SSD streaming on the Performance pane, or choose the Q2 model."
                    : "\(summary) Choose the Q2 model, or update ds4-server to stream Q4 from SSD."
            }
            if preloadingNGrams {
                let ngramGiB = qwenNGramByteCount.map {
                    UInt64(($0 + 536_870_912) / (1_024 * 1_024 * 1_024))
                } ?? 95
                // ds4 sizes the streaming expert cache without counting the
                // table, so streaming does not lower what preloading needs.
                let requiredGiB: UInt64 = (isQ4OrHigher ? 70 : 46) + ngramGiB + 24
                if memoryGiB < requiredGiB {
                    return nGramPreloadWarning(
                        ngramGiB: ngramGiB,
                        weightsGiB: isQ4OrHigher ? 70 : 42,
                        memoryGiB: memoryGiB
                    )
                }
            }
            return nil

        case .qwen435B:
            let isBF16 = hasBF16Experts
            if !streaming {
                if isBF16 && memoryGiB < 128 {
                    let consequence = memoryGiB < 96
                        ? "too much for this Mac's memory once context is added"
                        : "leaving little room for context on this Mac"
                    let summary = "\(displayName) BF16 needs about 67 GiB for its weights alone, \(consequence)."
                    if supportsSSDStreaming(on: target) {
                        return "\(summary) Turn on SSD streaming on the Performance pane, or choose the Q4 model."
                    }
                    return !isSplitQwenModel && target.serverStreamsQwenExperts
                        ? "\(summary) Choose the Q4 model, or update ds4-server to stream BF16 from SSD."
                        : "\(summary) Choose the Q4 model."
                }
                if !isBF16, let types = routedExpertTypes, !types.isEmpty, memoryGiB < 36 {
                    let summary = "\(displayName) Q4 needs about 23 GiB for its weights alone, leaving little room for context on this Mac."
                    return target.serverStreamsQwenExperts
                        ? "\(summary) Turn on SSD streaming on the Performance pane."
                        : "\(summary) Update ds4-server to stream experts from SSD."
                }
            }
            if preloadingNGrams {
                let ngramGiB = qwenNGramByteCount.map {
                    UInt64(($0 + 536_870_912) / (1_024 * 1_024 * 1_024))
                } ?? 38
                // BF16 weights (66.92 GiB) + n-grams (38.15 GiB) = 105.07 GiB
                // before macOS and context, which is tight even on 128 GB Macs.
                // As above, streaming does not lower the requirement.
                let requiredGiB: UInt64 = isBF16 ? 160 : 96
                if memoryGiB < requiredGiB {
                    return nGramPreloadWarning(
                        ngramGiB: ngramGiB,
                        weightsGiB: isBF16 ? 67 : 23,
                        memoryGiB: memoryGiB
                    )
                }
            }
            return nil

        case .deepSeek41, .mistral5Nano, .mistral5Flash:
            guard !streaming else { return nil }
            let isNano = family == .mistral5Nano
            let fallbackWeightsGiB: UInt64 = family == .deepSeek41 ? 152 : isNano ? 55 : 147
            guard let weightsGiB = residentWeightPressureGiB(
                memoryGiB: memoryGiB,
                fallbackWeightsGiB: fallbackWeightsGiB,
                headroomGiB: isNano ? 16 : Self.largeModelHeadroomGiB
            ) else { return nil }
            // ds4 refuses to start V4.1 resident without this headroom.
            let consequence = family == .deepSeek41 || memoryGiB <= weightsGiB
                ? "too much for this Mac's memory once context is added"
                : "leaving little room for context on this Mac"
            let action = isNano
                ? "Turn on SSD streaming on the Performance pane, or choose a smaller quantization."
                : "Turn on SSD streaming on the Performance pane."
            return "\(displayName) needs about \(weightsGiB) GiB for its weights alone, \(consequence). \(action)"

        default:
            return nil
        }
    }

    /// Rounded weight footprint in GiB when resident weights do not leave
    /// `headroomGiB` free in `memoryGiB`. The footprint is the file size less
    /// its disk-only tables. Returns nil when no file size (or fallback) is
    /// available or the weights fit within the headroom.
    func residentWeightPressureGiB(
        memoryGiB: UInt64,
        fallbackWeightsGiB: UInt64? = nil,
        headroomGiB: UInt64
    ) -> UInt64? {
        let bytesGiB = modelFileSizeBytes.map {
            ($0 - min($0, diskOnlyByteCount) + 536_870_912) / (1_024 * 1_024 * 1_024)
        }
        guard let weightsGiB = bytesGiB ?? fallbackWeightsGiB,
              weightsGiB > 0,
              memoryGiB < weightsGiB + headroomGiB
        else { return nil }
        return weightsGiB
    }
    /// The largest context this model is given by default when the Mac's
    /// memory rules out its native one. Qwen4-35B BF16 weights are 66.92 GiB,
    /// and the native context adds about 50 GiB: together more than a 128 GB
    /// Mac's GPU working set.
    func memoryLimitedContext(
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Int? {
        guard family == .qwen435B, hasBF16Experts,
              physicalMemoryBytes < 192 * 1_024 * 1_024 * 1_024 else { return nil }
        return 262_144
    }
    /// The graph memory ds4 reserves for Qwen4-35B-A3B, in GiB. It grows with
    /// the context, with the prefill chunk (at most the context) and with
    /// their product. The coefficients are a fit to 14 reserves ds4 printed
    /// for 8,192 to 1,048,576 tokens and chunks of 2,048 to 65,536; each
    /// is within 0.003 GiB, and a 54-point grid over that range within 0.005.
    static func qwenGraphReserveGiB(ctxSize: Int, prefillChunk: Int) -> Double {
        let ctx = Double(ctxSize)
        let chunk = Double(min(ctxSize, prefillChunk > 0 ? prefillChunk : 8_192))
        return 2.6894770535e-05 * ctx + 0.2634144515 + chunk * (6.828379453e-04 + 1.862589853e-09 * ctx)
    }
    /// What ds4 holds before the BF16 expert cache when it streams experts:
    /// resident weights (5.41), prefill staging (3.00), its runtime reserve
    /// (2.00), the built-in vision encoder (0.84) when it loads one, and the
    /// graph. An external vision file, which ds4 also counts, is not.
    static func qwenBF16StreamingFixedGiB(
        ctxSize: Int,
        prefillChunk: Int,
        builtInVision: Bool
    ) -> Double {
        5.41 + 3.00 + 2.00 + (builtInVision ? 0.84 : 0)
            + qwenGraphReserveGiB(ctxSize: ctxSize, prefillChunk: prefillChunk)
    }
    /// The GPU working set Metal recommends, or 0 without a Metal device.
    static let gpuWorkingSetBytes: UInt64 =
        MTLCreateSystemDefaultDevice().map { UInt64($0.recommendedMaxWorkingSetSize) } ?? 0
    /// A warning when the entered context exceeds `memoryLimitedContext`.
    /// A launch that streams experts from SSD is warned only when ds4 would
    /// refuse it: ds4 stops when the fixed memory above leaves no room for
    /// one expert inside its budget, the smaller of seven eighths of the
    /// Mac's memory and Metal's recommended working set. `prefillChunk` is
    /// the draft's chunk, 0 for ds4's default of 8,192.
    func contextMemoryWarning(
        ctxSize: Int,
        prefillChunk: Int = 0,
        ssdStreamingEnabled: Bool = false,
        target: DS4LaunchTarget = .unknown,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        gpuWorkingSetBytes: UInt64 = DS4ModelProfile.gpuWorkingSetBytes
    ) -> String? {
        let canStream = supportsSSDStreaming(on: target)
        if ssdStreamingEnabled && canStream {
            guard family == .qwen435B, hasBF16Experts else { return nil }
            let gib = Double(1_024 * 1_024 * 1_024)
            let host = Double(physicalMemoryBytes) / gib * 7 / 8
            let recommended = gpuWorkingSetBytes > 0 ? Double(gpuWorkingSetBytes) / gib : host
            let budget = min(host, recommended)
            let fixed = Self.qwenBF16StreamingFixedGiB(
                ctxSize: ctxSize,
                prefillChunk: prefillChunk,
                builtInVision: usesBuiltInVision(on: target)
            )
            let expertGiB = 6.0 / 1_024
            guard fixed + expertGiB > budget else { return nil }
            return "\(displayName) BF16 with SSD streaming needs about \(Int(fixed.rounded())) GiB before its expert cache at this context size and prefill chunk. ds4 allows about \(Int(budget.rounded())) GiB on this Mac and will not start. Lower the context size or the prefill chunk."
        }
        guard let limit = memoryLimitedContext(physicalMemoryBytes: physicalMemoryBytes),
              ctxSize > limit else { return nil }
        let advice = canStream
            ? "Lower the context size, turn on SSD streaming, or choose the Q4 model."
            : "Lower the context size, or choose the Q4 model."
        return "\(displayName) BF16 above \(limit.groupedText) tokens can push this Mac into swap and slow generation severely. \(advice)"
    }
    private func nGramPreloadWarning(ngramGiB: UInt64, weightsGiB: UInt64, memoryGiB: UInt64) -> String {
        let consequence = ngramGiB + weightsGiB > memoryGiB
            ? "which together with the model's weights is more than this Mac has"
            : "leaving little room on this Mac"
        return "Preloading \(displayName) BF16 n-grams adds about \(ngramGiB) GiB of host RAM, \(consequence). Turn off n-gram preloading to read selected rows from disk."
    }
    /// Qwen and Mistral 5 fill their SSD expert caches on demand: ds4 uses
    /// only `--ssd-streaming` and `--ssd-streaming-cache-experts` for them,
    /// and reads the cold, full-layer, and preload options only on DeepSeek
    /// and GLM paths.
    var fillsSSDExpertCacheOnDemand: Bool { isQwen || isMistral5 }
    var supportsManualPrefill: Bool { family == .deepSeek || isQwen || isMistral5 || family == .unknown }
    var requiresFullPower: Bool {
        switch family {
        case .deepSeek41, .qwen38, .qwen435B, .glm52, .glm53Full, .glm53Flash, .glm5Full,
             .mistral5Nano, .mistral5Flash, .mistral5: return true
        default: return false
        }
    }
    var isGLM: Bool {
        switch family {
        case .glm52, .glm53Full, .glm53Flash, .glm5Full: return true
        default: return false
        }
    }
    var isFullGLM: Bool { family == .glm52 || family == .glm53Full || family == .glm5Full }
    private var routedLayerCount: Int? {
        if isMistral5 {
            guard let layers = mistral5MoELayerCount, layers > 0 else { return nil }
            return layers
        }
        guard let blocks = blockCount, blocks > 0 else { return nil }
        let nextn = min(blocks, max(0, nextnPredictLayers ?? 0))
        let normalLayers = blocks - nextn
        let dense = min(normalLayers, max(0, leadingDenseBlockCount ?? 0))
        return normalLayers - dense
    }
    var eligibleStreamingLayerCount: Int? {
        guard isFullGLM else { return nil }
        return routedLayerCount
    }
    var cacheableExpertCount: Int? {
        guard let layers = routedLayerCount, let experts = expertCount else { return nil }
        guard layers > 0, experts > 0, layers <= Int.max / experts else { return nil }
        return layers * experts
    }
    var isKnown: Bool { family != .unknown && family != .supportModel }
    var isSupportArtifact: Bool { family == .supportModel }
    /// Identity shared by resources that are interchangeable across models.
    /// Most resources are chosen by family, but DeepSeek Flash Vision
    /// Experimental needs its own checkpoint-matched encoders and support
    /// files. A recent list keyed by this value follows the file rather than
    /// the quant.
    var recentResourceScope: String {
        isFlashVisionExperimental ? "deepSeekFlashVisionExperimental" : family.rawValue
    }

    static let unknown = Self(family: .unknown, architecture: nil)
    static let bf16TensorType: UInt32 = 30
    /// Memory a Mac needs beyond the resident weights of DeepSeek V4.1 Flash
    /// or Mistral 5 Flash to run them without SSD streaming. The GPU may use
    /// only part of memory, about 30 GiB less than all of it on a 192 or
    /// 256 GiB Mac, and context and runtime buffers need about 15 GiB more.
    static let largeModelHeadroomGiB: UInt64 = 48
    static let trellisTensorTypes: Set<UInt32> = [128, 129]
    static let qwen435BEmbeddingLength = 2_048
    static let mistral5NanoEmbeddingLength = 3_072
    static let mistral5FlashEmbeddingLength = 5_632
    private static let proBlockCount = 61
    private static let proEmbeddingLength = 7_168

    static func from(architecture: String) -> Self {
        let normalized = architecture.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "glm5-next":
            return Self(family: .glm53Flash, architecture: normalized)
        case "glm-dsa":
            return Self(family: .glm5Full, architecture: normalized)
        case "deepseek4":
            return Self(family: .deepSeek, architecture: normalized)
        case "deepseek41":
            return Self(family: .deepSeek41, architecture: normalized, contextLength: 1_048_576)
        case "qwen4exp":
            return Self(family: .qwen38, architecture: normalized, contextLength: 262_144)
        case "mistral5":
            return Self(family: .mistral5, architecture: normalized, contextLength: 262_144)
        case "deepseek4_mtp_support":
            return Self(family: .supportModel, architecture: normalized)
        case "deepseek4-dspark", "deepseek41-dspark", "glm5-next-vision",
             "deepseek4-vision", "mistral5-vision", "clip":
            return Self(family: .supportModel, architecture: normalized)
        default:
            return Self(family: .unknown, architecture: normalized)
        }
    }
}

enum QwenMTPDepth: String, Codable, CaseIterable, Equatable {
    case automatic
    case oneDraft
    case twoDrafts

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .oneDraft: return "One draft token"
        case .twoDrafts: return "Two draft tokens"
        }
    }

    var environmentValue: String {
        switch self {
        case .automatic: return "0"
        case .oneDraft: return "2"
        case .twoDrafts: return "3"
        }
    }
}

enum QwenYarnFactor: String, Codable, CaseIterable, Equatable {
    case off
    case two
    case four

    var title: String {
        switch self {
        case .off: return "Off"
        case .two: return "2×"
        case .four: return "4×"
        }
    }

    var multiplier: Int {
        switch self {
        case .off: return 1
        case .two: return 2
        case .four: return 4
        }
    }

    var environmentValue: String? {
        self == .off ? nil : String(multiplier)
    }
}

/// The model-specific part of ServerConfiguration.Config. The selected main
/// model remains in Config; these values are remembered independently for
/// every model path.
struct DS4TuningProfile: Codable, Equatable {
    static let flashDSparkDefaultPath =
        "gguf/DeepSeek-V4-Flash-DSpark-support-0731.gguf"
    static let deepSeek41DSparkDefaultPath =
        "gguf/DeepSeek-V4.1-Flash-DSpark.gguf"

    var defaultTokens = 0
    var ctxSize = 1_000_000
    var threads = 0
    var powerPercent = 100
    var prefillChunk = 0
    var warmWeights = false
    var quality = false
    var qwenNGramsInRAM = false
    var batchedSessions = 0
    var mixedPrefillQuantum = 128
    var ssdStreamingEnabled = false
    var ssdStreamingCold = false
    var ssdStreamingCacheExperts = ""
    var ssdStreamingFullLayers = -1
    var ssdStreamingPreloadExperts = 0
    var kvDiskEnabled = false
    var kvDiskSpaceMB = 131_072
    var kvCacheMinTokens = 512
    var kvCacheColdMaxTokens = 30_000
    var kvCacheContinuedIntervalTokens = 25_000
    var kvCacheBoundaryTrimTokens = 32
    var kvCacheBoundaryAlignTokens = 2_048
    var kvCacheRejectDifferentQuant = false
    var disableExactDSMLToolReplay = false
    var toolMemoryMaxIDs = 100_000

    var mtpPath = Self.flashDSparkDefaultPath
    var qwenMTPDepth = QwenMTPDepth.automatic
    var qwenYarnFactor = QwenYarnFactor.off
    var qwenImageMaxTokens = 1_024
    var mtpDraft = 1
    var mtpMargin = 3.0
    var mtpMode: MTPMode = .off
    var visionPath = ""
    var visionEnabled = false
    var mtpTiming = false
    var mtpExactSampling = false
    var dsparkConfidence: Double?
    var dsparkStrict = false
    var simulateUsedMemory = ""

    static func defaults(
        for family: DS4ModelFamily,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Self {
        let gibibyte = UInt64(1_024 * 1_024 * 1_024)
        let memoryGiB = physicalMemoryBytes / gibibyte
        var profile = Self()
        profile.ctxSize = memoryGiB >= 128 ? 262_144 : 131_072
        switch family {
        case .deepSeek:
            profile.ctxSize = max(profile.ctxSize, 393_216)
        case .qwen38:
            // Coding agents need the native 262,144-token context. On 96 GB
            // the Q2 pack plans 55.84 GiB there at a 4,096 chunk; on 64 GB
            // its 53.11 GiB at 2,048 exceeds the default GPU working set.
            if memoryGiB >= 128 {
                profile.prefillChunk = 0
            } else if memoryGiB >= 96 {
                profile.ctxSize = 262_144
                profile.prefillChunk = 4_096
            } else {
                profile.prefillChunk = 2_048
            }
        case .qwen435B:
            // Qwen4-35B-A3B Q4 weights are 22.71 GiB with n-grams on disk, and
            // 40 trunk layers with 2 KV heads keep context memory modest.
            if memoryGiB >= 128 {
                profile.ctxSize = 1_048_576
                profile.prefillChunk = 0
            } else if memoryGiB >= 64 {
                profile.ctxSize = 262_144
                profile.prefillChunk = 4_096
            } else {
                profile.ctxSize = 131_072
                profile.prefillChunk = 2_048
            }
        case .glm52, .glm53Full, .glm5Full:
            profile.ssdStreamingEnabled = true
            if family != .glm52 { profile.mixedPrefillQuantum = 1_024 }
        case .glm53Flash:
            profile.mixedPrefillQuantum = 1_024
        case .deepSeek41:
            // The smallest V4.1 Flash GGUFs hold 152 GiB of resident weights,
            // and ds4 streams them only when asked to.
            if memoryGiB < 152 + DS4ModelProfile.largeModelHeadroomGiB {
                profile.ssdStreamingEnabled = true
            }
        case .mistral5Flash:
            // Even the smallest Mistral 5 Flash GGUF (~134 GiB) exceeds 128 GB Macs.
            if memoryGiB < 192 {
                profile.ssdStreamingEnabled = true
            }
        default:
            break
        }
        return profile
    }

    static func defaults(
        for modelProfile: DS4ModelProfile,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Self {
        var profile = defaults(
            for: modelProfile.family,
            physicalMemoryBytes: physicalMemoryBytes
        )
        if modelProfile.family == .mistral5Flash || modelProfile.family == .deepSeek41,
           modelProfile.residentWeightPressureGiB(
               memoryGiB: physicalMemoryBytes / (1_024 * 1_024 * 1_024),
               headroomGiB: DS4ModelProfile.largeModelHeadroomGiB
           ) != nil {
            profile.ssdStreamingEnabled = true
        }
        if let limit = modelProfile.memoryLimitedContext(physicalMemoryBytes: physicalMemoryBytes) {
            profile.ctxSize = min(profile.ctxSize, limit)
        }
        if let contextLength = modelProfile.contextLength, contextLength > 0 {
            profile.ctxSize = min(profile.ctxSize, contextLength)
        }
        if profile.prefillChunk > 0 {
            profile.prefillChunk = min(profile.prefillChunk, profile.ctxSize)
        }
        if modelProfile.family == .deepSeek41 {
            profile.mtpPath = Self.deepSeek41DSparkDefaultPath
        }
        if (modelProfile.isQwen || modelProfile.isMistral5) && modelProfile.supportsEmbeddedMTP {
            profile.mtpMode = .embedded
            if modelProfile.isQwen {
                profile.qwenMTPDepth = .automatic
            }
        }
        return profile
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        defaultTokens = try c.decodeIfPresent(Int.self, forKey: .defaultTokens) ?? defaultTokens
        ctxSize = try c.decodeIfPresent(Int.self, forKey: .ctxSize) ?? ctxSize
        threads = try c.decodeIfPresent(Int.self, forKey: .threads) ?? threads
        powerPercent = try c.decodeIfPresent(Int.self, forKey: .powerPercent) ?? powerPercent
        prefillChunk = try c.decodeIfPresent(Int.self, forKey: .prefillChunk) ?? prefillChunk
        warmWeights = try c.decodeIfPresent(Bool.self, forKey: .warmWeights) ?? warmWeights
        quality = try c.decodeIfPresent(Bool.self, forKey: .quality) ?? quality
        qwenNGramsInRAM = try c.decodeIfPresent(Bool.self, forKey: .qwenNGramsInRAM) ?? qwenNGramsInRAM
        batchedSessions = try c.decodeIfPresent(Int.self, forKey: .batchedSessions) ?? batchedSessions
        mixedPrefillQuantum = try c.decodeIfPresent(Int.self, forKey: .mixedPrefillQuantum) ?? mixedPrefillQuantum
        ssdStreamingEnabled = try c.decodeIfPresent(Bool.self, forKey: .ssdStreamingEnabled) ?? ssdStreamingEnabled
        ssdStreamingCold = try c.decodeIfPresent(Bool.self, forKey: .ssdStreamingCold) ?? ssdStreamingCold
        ssdStreamingCacheExperts = try c.decodeIfPresent(String.self, forKey: .ssdStreamingCacheExperts) ?? ssdStreamingCacheExperts
        ssdStreamingFullLayers = try c.decodeIfPresent(Int.self, forKey: .ssdStreamingFullLayers) ?? ssdStreamingFullLayers
        ssdStreamingPreloadExperts = try c.decodeIfPresent(Int.self, forKey: .ssdStreamingPreloadExperts) ?? ssdStreamingPreloadExperts
        kvDiskEnabled = try c.decodeIfPresent(Bool.self, forKey: .kvDiskEnabled) ?? kvDiskEnabled
        kvDiskSpaceMB = try c.decodeIfPresent(Int.self, forKey: .kvDiskSpaceMB) ?? kvDiskSpaceMB
        kvCacheMinTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheMinTokens) ?? kvCacheMinTokens
        kvCacheColdMaxTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheColdMaxTokens) ?? kvCacheColdMaxTokens
        kvCacheContinuedIntervalTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheContinuedIntervalTokens) ?? kvCacheContinuedIntervalTokens
        kvCacheBoundaryTrimTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheBoundaryTrimTokens) ?? kvCacheBoundaryTrimTokens
        kvCacheBoundaryAlignTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheBoundaryAlignTokens) ?? kvCacheBoundaryAlignTokens
        kvCacheRejectDifferentQuant = try c.decodeIfPresent(Bool.self, forKey: .kvCacheRejectDifferentQuant) ?? kvCacheRejectDifferentQuant
        disableExactDSMLToolReplay = try c.decodeIfPresent(Bool.self, forKey: .disableExactDSMLToolReplay) ?? disableExactDSMLToolReplay
        toolMemoryMaxIDs = try c.decodeIfPresent(Int.self, forKey: .toolMemoryMaxIDs) ?? toolMemoryMaxIDs
        mtpPath = try c.decodeIfPresent(String.self, forKey: .mtpPath) ?? mtpPath
        qwenMTPDepth = try c.decodeIfPresent(QwenMTPDepth.self, forKey: .qwenMTPDepth) ?? qwenMTPDepth
        qwenYarnFactor = try c.decodeIfPresent(QwenYarnFactor.self, forKey: .qwenYarnFactor) ?? qwenYarnFactor
        qwenImageMaxTokens = try c.decodeIfPresent(Int.self, forKey: .qwenImageMaxTokens) ?? qwenImageMaxTokens
        mtpDraft = try c.decodeIfPresent(Int.self, forKey: .mtpDraft) ?? mtpDraft
        mtpMargin = try c.decodeIfPresent(Double.self, forKey: .mtpMargin) ?? mtpMargin
        mtpMode = try c.decodeIfPresent(MTPMode.self, forKey: .mtpMode) ?? mtpMode
        visionPath = try c.decodeIfPresent(String.self, forKey: .visionPath) ?? visionPath
        visionEnabled = try c.decodeIfPresent(Bool.self, forKey: .visionEnabled)
            ?? !visionPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        mtpTiming = try c.decodeIfPresent(Bool.self, forKey: .mtpTiming) ?? mtpTiming
        mtpExactSampling = try c.decodeIfPresent(Bool.self, forKey: .mtpExactSampling) ?? mtpExactSampling
        if c.contains(.dsparkConfidence) {
            dsparkConfidence = try c.decode(Double?.self, forKey: .dsparkConfidence)
        }
        dsparkStrict = try c.decodeIfPresent(Bool.self, forKey: .dsparkStrict) ?? dsparkStrict
        simulateUsedMemory = try c.decodeIfPresent(String.self, forKey: .simulateUsedMemory) ?? simulateUsedMemory
    }

    init(configuration: ServerConfiguration.Config) {
        defaultTokens = configuration.defaultTokens
        ctxSize = configuration.ctxSize
        threads = configuration.threads
        powerPercent = configuration.powerPercent
        prefillChunk = configuration.prefillChunk
        warmWeights = configuration.warmWeights
        quality = configuration.quality
        qwenNGramsInRAM = configuration.qwenNGramsInRAM
        batchedSessions = configuration.batchedSessions
        mixedPrefillQuantum = configuration.mixedPrefillQuantum
        ssdStreamingEnabled = configuration.ssdStreamingEnabled
        ssdStreamingCold = configuration.ssdStreamingCold
        ssdStreamingCacheExperts = configuration.ssdStreamingCacheExperts
        ssdStreamingFullLayers = configuration.ssdStreamingFullLayers
        ssdStreamingPreloadExperts = configuration.ssdStreamingPreloadExperts
        kvDiskEnabled = configuration.kvDiskEnabled
        kvDiskSpaceMB = configuration.kvDiskSpaceMB
        kvCacheMinTokens = configuration.kvCacheMinTokens
        kvCacheColdMaxTokens = configuration.kvCacheColdMaxTokens
        kvCacheContinuedIntervalTokens = configuration.kvCacheContinuedIntervalTokens
        kvCacheBoundaryTrimTokens = configuration.kvCacheBoundaryTrimTokens
        kvCacheBoundaryAlignTokens = configuration.kvCacheBoundaryAlignTokens
        kvCacheRejectDifferentQuant = configuration.kvCacheRejectDifferentQuant
        disableExactDSMLToolReplay = configuration.disableExactDSMLToolReplay
        toolMemoryMaxIDs = configuration.toolMemoryMaxIDs
        mtpPath = configuration.mtpPath
        qwenMTPDepth = configuration.qwenMTPDepth
        qwenYarnFactor = configuration.qwenYarnFactor
        qwenImageMaxTokens = configuration.qwenImageMaxTokens
        mtpDraft = configuration.mtpDraft
        mtpMargin = configuration.mtpMargin
        mtpMode = configuration.mtpMode
        visionPath = configuration.visionPath
        visionEnabled = configuration.visionEnabled
        mtpTiming = configuration.mtpTiming
        mtpExactSampling = configuration.mtpExactSampling
        dsparkConfidence = configuration.dsparkConfidence
        dsparkStrict = configuration.dsparkStrict
        simulateUsedMemory = configuration.simulateUsedMemory
    }

    func applying(to configuration: inout ServerConfiguration.Config) {
        configuration.defaultTokens = defaultTokens
        configuration.ctxSize = ctxSize
        configuration.threads = threads
        configuration.powerPercent = powerPercent
        configuration.prefillChunk = prefillChunk
        configuration.warmWeights = warmWeights
        configuration.quality = quality
        configuration.qwenNGramsInRAM = qwenNGramsInRAM
        configuration.batchedSessions = batchedSessions
        configuration.mixedPrefillQuantum = mixedPrefillQuantum
        configuration.ssdStreamingEnabled = ssdStreamingEnabled
        configuration.ssdStreamingCold = ssdStreamingCold
        configuration.ssdStreamingCacheExperts = ssdStreamingCacheExperts
        configuration.ssdStreamingFullLayers = ssdStreamingFullLayers
        configuration.ssdStreamingPreloadExperts = ssdStreamingPreloadExperts
        configuration.kvDiskEnabled = kvDiskEnabled
        configuration.kvDiskSpaceMB = kvDiskSpaceMB
        configuration.kvCacheMinTokens = kvCacheMinTokens
        configuration.kvCacheColdMaxTokens = kvCacheColdMaxTokens
        configuration.kvCacheContinuedIntervalTokens = kvCacheContinuedIntervalTokens
        configuration.kvCacheBoundaryTrimTokens = kvCacheBoundaryTrimTokens
        configuration.kvCacheBoundaryAlignTokens = kvCacheBoundaryAlignTokens
        configuration.kvCacheRejectDifferentQuant = kvCacheRejectDifferentQuant
        configuration.disableExactDSMLToolReplay = disableExactDSMLToolReplay
        configuration.toolMemoryMaxIDs = toolMemoryMaxIDs
        configuration.mtpPath = mtpPath
        configuration.qwenMTPDepth = qwenMTPDepth
        configuration.qwenYarnFactor = qwenYarnFactor
        configuration.qwenImageMaxTokens = qwenImageMaxTokens
        configuration.mtpDraft = mtpDraft
        configuration.mtpMargin = mtpMargin
        configuration.mtpMode = mtpMode
        configuration.visionPath = visionPath
        configuration.visionEnabled = visionEnabled
        configuration.mtpTiming = mtpTiming
        configuration.mtpExactSampling = mtpExactSampling
        configuration.dsparkConfidence = dsparkConfidence
        configuration.dsparkStrict = dsparkStrict
        configuration.simulateUsedMemory = simulateUsedMemory
    }
}

enum MTPMode: String, Codable, CaseIterable, Equatable {
    case off
    case embedded
    case external
    case dspark

    var title: String {
        switch self {
        case .off: return "Off"
        case .embedded: return "Embedded MTP"
        case .external: return "Legacy MTP"
        case .dspark: return "DSpark"
        }
    }
}

/// The two kinds of external DeepSeek support GGUF understood by ds4-server.
/// The remaining cases distinguish a path that cannot be inspected from a
/// readable GGUF that is not a support model, so the UI can avoid treating
/// those situations as interchangeable.
enum DS4SupportKind: Equatable {
    case legacyMTP
    case dspark
    case notSupportModel
    case unrecognized
    case unavailable

    var title: String {
        switch self {
        case .legacyMTP: return "Legacy MTP"
        case .dspark: return "DSpark"
        case .notSupportModel: return "Not a support GGUF"
        case .unrecognized: return "Unrecognized GGUF"
        case .unavailable: return "Unavailable"
        }
    }
}

struct DS4SupportProfile: Equatable {
    let kind: DS4SupportKind
    let architecture: String?
    /// Emitted for V4.1 DSpark drafters; V4 Flash drafters leave it unset.
    /// ds4 checks it on every support GGUF, legacy MTP included.
    let targetArchitecture: String?
    let checkpointVariant: String?
    let sourceRevision: String?

    init(
        kind: DS4SupportKind,
        architecture: String?,
        targetArchitecture: String? = nil,
        checkpointVariant: String? = nil,
        sourceRevision: String? = nil
    ) {
        self.kind = kind
        self.architecture = architecture
        self.targetArchitecture = targetArchitecture
        self.checkpointVariant = checkpointVariant
        self.sourceRevision = sourceRevision
    }

    static let unavailable = Self(kind: .unavailable, architecture: nil)
    static let unrecognized = Self(kind: .unrecognized, architecture: nil)

    var isUsable: Bool {
        kind == .legacyMTP || kind == .dspark
    }

    /// True for a support GGUF built for the Vision Experimental checkpoint.
    var isFlashVisionExperimental: Bool {
        checkpointVariant == DS4Checkpoint.flashVisionExperimentalVariant
    }

    /// A V4.1 drafter names its family in both its architecture and its
    /// target architecture.
    private var isDeepSeek41: Bool {
        architecture == "deepseek41-dspark" && targetArchitecture == "deepseek41"
    }

    /// The checkpoint the family metadata names, or nil when those fields
    /// disagree or name an unknown family. ds4 rejects such a file for every
    /// main model.
    var checkpointName: String? {
        if isDeepSeek41 {
            return isFlashVisionExperimental ? nil : "DeepSeek V4.1 Flash"
        }
        guard architecture != "deepseek41-dspark",
              targetArchitecture == nil || targetArchitecture == "deepseek4"
        else { return nil }
        return isFlashVisionExperimental
            ? "DeepSeek V4 Flash Vision Experimental"
            : "DeepSeek V4 Flash"
    }

    /// Mirrors ds4's support_model_checkpoint_compatible. V4.1 and V4 Flash
    /// drafters use separate metadata and runtime graphs. A Vision
    /// Experimental V4 model also needs a support GGUF tagged with its variant
    /// and pinned revision; every other V4 model rejects such a file.
    func isCompatible(with model: DS4ModelProfile) -> Bool {
        switch model.family {
        case .deepSeek41:
            return kind == .dspark && isDeepSeek41 && !isFlashVisionExperimental
        case .deepSeek:
            if architecture == "deepseek41-dspark" ||
                (targetArchitecture != nil && targetArchitecture != "deepseek4") {
                return false
            }
        default:
            return false
        }
        if model.isFlashVisionExperimental {
            return isFlashVisionExperimental &&
                sourceRevision == DS4Checkpoint.flashVisionExperimentalRevision
        }
        return !isFlashVisionExperimental
    }
}

enum DS4VisionKind: Equatable {
    case glm53Flash
    case deepSeek41
    case deepSeekVision
    case qwen38
    case mistral5
    case incompatible
    case unavailable
}

struct DS4VisionProfile: Equatable {
    let kind: DS4VisionKind
    let architecture: String?
    let projectionDimension: Int?
    let sourceRevision: String?

    init(
        kind: DS4VisionKind,
        architecture: String?,
        projectionDimension: Int?,
        sourceRevision: String? = nil
    ) {
        self.kind = kind
        self.architecture = architecture
        self.projectionDimension = projectionDimension
        self.sourceRevision = sourceRevision
    }

    static let unavailable = Self(kind: .unavailable, architecture: nil, projectionDimension: nil)

    func isCompatible(
        with model: DS4ModelProfile,
        on target: DS4LaunchTarget = .unknown
    ) -> Bool {
        switch (kind, model.family) {
        case (.glm53Flash, .glm53Flash):
            return true
        case (.deepSeek41, .deepSeek41):
            guard projectionDimension == DS4Checkpoint.deepSeek41VisionProjection,
                  let visionRevision = sourceRevision, !visionRevision.isEmpty
            else { return false }
            // Older servers check only the encoder, which must be the original
            // release's, and load it with any V4.1 language GGUF.
            if target.serverPinsDeepSeek41VisionRevision {
                return visionRevision.utf8.elementsEqual(
                    DS4Checkpoint.deepSeek41OriginalVisionRevision.utf8
                )
            }
            // Current servers require the language GGUF's revision, byte for byte.
            guard let modelRevision = model.sourceRevision else { return false }
            return visionRevision.utf8.elementsEqual(modelRevision.utf8)
        case (.deepSeekVision, _) where model.isFlashVisionExperimental:
            return projectionDimension == DS4Checkpoint.flashVisionExperimentalProjection
        case (.qwen38, _) where model.isQwen:
            guard let projectionDimension, let embedding = model.embeddingLength else { return true }
            return projectionDimension == embedding
        case (.mistral5, _) where model.isMistral5:
            guard let projectionDimension else { return false }
            guard let embedding = model.embeddingLength else { return true }
            return projectionDimension == embedding
        default:
            return false
        }
    }
}

// MARK: - Minimal GGUF metadata reader

/// Reads only the GGUF header and metadata needed for capability detection. It
/// seeks past tensor data and tokenizer arrays, so selecting a 100 GB model
/// never loads the model into memory.
enum GGUFModelInspector {
    static func hasGGUFMagic(at path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x47, 0x47, 0x55, 0x46])
    }

    static func profile(for path: String) -> DS4ModelProfile {
        return profile(for: path, relativeTo: nil)
    }

    static func profile(for path: String, relativeTo directory: String?) -> DS4ModelProfile {
        guard let candidate = readableCandidate(for: path, relativeTo: directory) else {
            return .unknown
        }
        do {
            return try profile(at: candidate)
        } catch {
            return .unknown
        }
    }

    static func profile(at path: String) throws -> DS4ModelProfile {
        let reader = try GGUFReader(path: path)
        return try reader.architectureProfile()
    }

    static func supportProfile(for path: String) -> DS4SupportProfile {
        supportProfile(for: path, relativeTo: nil)
    }

    static func supportProfile(for path: String, relativeTo directory: String?) -> DS4SupportProfile {
        guard let candidate = readableCandidate(for: path, relativeTo: directory) else {
            return .unavailable
        }
        do {
            return try supportProfile(at: candidate)
        } catch {
            return .unrecognized
        }
    }

    static func supportProfile(at path: String) throws -> DS4SupportProfile {
        let reader = try GGUFReader(path: path)
        return try reader.supportProfile()
    }

    static func visionProfile(for path: String, relativeTo directory: String?) -> DS4VisionProfile {
        guard let candidate = readableCandidate(for: path, relativeTo: directory) else {
            return .unavailable
        }
        return (try? GGUFReader(path: candidate).visionProfile())
            ?? DS4VisionProfile(kind: .incompatible, architecture: nil, projectionDimension: nil)
    }

    static func isGLM53VisionEncoder(at path: String) -> Bool {
        (try? GGUFReader(path: path).visionProfile().kind) == .glm53Flash
    }

    /// Returns nil when the path is empty or unavailable, and false when a
    /// readable file is not the required GLM 5.3 vision encoder.
    static func visionPathIsValid(for path: String, relativeTo directory: String?) -> Bool? {
        guard let candidate = readableCandidate(for: path, relativeTo: directory) else {
            return nil
        }
        return isGLM53VisionEncoder(at: candidate)
    }

    /// Resolve a configured path for inspection, or nil when it is unset or
    /// unreadable. Resolution goes through DS4ServerCommand.resolving so the
    /// file inspected here is the file the launched server will open.
    ///
    /// The empty check is load-bearing, not defensive: an unset path must not
    /// fall through to the server directory.
    private static func readableCandidate(for path: String, relativeTo directory: String?) -> String? {
        let candidate = DS4ServerCommand.resolving(path, relativeTo: directory ?? "")
        guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              FileManager.default.isReadableRegularFile(atPath: candidate)
        else { return nil }
        return candidate
    }
}

private final class GGUFReader {
    private let path: String
    private let handle: FileHandle
    private let fileSize: UInt64
    private var offset: UInt64 = 0

    init(path: String) throws {
        self.path = path
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        handle = try FileHandle(forReadingFrom: url)
        fileSize = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
    }

    deinit { try? handle.close() }

    private static let qwenSplitFirstSuffix = "-00001-of-00003.gguf"

    func architectureProfile() throws -> DS4ModelProfile {
        let snapshot = try inspect()
        let splitCount = snapshot.positiveInteger("split.count")
        let splitNo = snapshot.nonnegativeInteger("split.no")
        guard let architecture = snapshot.string("general.architecture") else {
            if splitCount == 3, let splitNo, splitNo > 0 {
                var profile = DS4ModelProfile.unknown
                profile.splitModelError =
                    "Choose the first shard (\(Self.qwenSplitFirstSuffix)) of the three-part Qwen BF16 GGUF."
                return profile
            }
            throw ReaderError.invalidFile
        }
        var profile = DS4ModelProfile.from(architecture: architecture)
        let prefix = profile.architecture ?? ""
        if profile.family == .glm5Full {
            let identity = [
                snapshot.string("general.version"),
                snapshot.string("general.name"),
                snapshot.string("general.basename")
            ].compactMap { $0 }.joined(separator: " ").lowercased()
            if identity.contains("5.3") {
                profile = DS4ModelProfile(family: .glm53Full, architecture: prefix)
            } else if identity.contains("5.2") {
                profile = DS4ModelProfile(family: .glm52, architecture: prefix)
            }
        }
        if profile.family == .qwen38,
           snapshot.positiveInteger("qwen4exp.embedding_length") == DS4ModelProfile.qwen435BEmbeddingLength {
            profile = DS4ModelProfile(family: .qwen435B, architecture: prefix, contextLength: 1_048_576)
        }
        if profile.family == .mistral5 {
            switch snapshot.positiveInteger("mistral5.embedding_length") {
            case DS4ModelProfile.mistral5NanoEmbeddingLength:
                profile = DS4ModelProfile(family: .mistral5Nano, architecture: prefix, contextLength: 262_144)
            case DS4ModelProfile.mistral5FlashEmbeddingLength:
                profile = DS4ModelProfile(family: .mistral5Flash, architecture: prefix, contextLength: 262_144)
            default:
                break
            }
        }
        // ds4 reads the DeepSeek V4.1 shape under its Hugging Face config
        // names; the other families use the llama.cpp names.
        let shape = profile.family == .deepSeek41
            ? (context: "max_position_embeddings", blocks: "num_hidden_layers",
               experts: "n_routed_experts", embedding: "hidden_size")
            : (context: "context_length", blocks: "block_count",
               experts: "expert_count", embedding: "embedding_length")
        profile.contextLength = snapshot.positiveInteger("\(prefix).\(shape.context)")
            ?? profile.contextLength
        profile.blockCount = snapshot.positiveInteger("\(prefix).\(shape.blocks)")
        profile.expertCount = snapshot.positiveInteger("\(prefix).\(shape.experts)")
        profile.leadingDenseBlockCount = snapshot.nonnegativeInteger("\(prefix).leading_dense_block_count")
        profile.nextnPredictLayers = snapshot.nonnegativeInteger("\(prefix).nextn_predict_layers")
        profile.embeddingLength = snapshot.positiveInteger("\(prefix).\(shape.embedding)")
        profile.qwenNGramRowCount = snapshot.positiveInteger("qwen4exp.ple.row_count")
            ?? Self.derivedQwenNGramRowCount(from: snapshot)
        profile.qwenNGramRowDimension = snapshot.positiveInteger("qwen4exp.embedding_length_per_layer_input")
        if profile.isQwen {
            var ngramDimensions = snapshot.qwenNGramDimensions
            var ngramType = snapshot.qwenNGramType
            var routedExpertTypes = snapshot.routedExpertTypes
            if let splitCount {
                profile.isSplitQwenModel = true
                let splitResult = inspectQwenSplitShards(
                    firstShard: snapshot,
                    splitCount: splitCount,
                    splitNo: splitNo
                )
                profile.splitModelError = splitResult.error
                if let mergedTypes = splitResult.routedExpertTypes {
                    routedExpertTypes.formUnion(mergedTypes)
                }
                if let splitNGramDimensions = splitResult.ngramDimensions {
                    ngramDimensions = splitNGramDimensions
                    ngramType = splitResult.ngramType
                }
            }
            if let dimensions = ngramDimensions,
               let rowCount = profile.qwenNGramRowCount,
               let rowDimension = profile.qwenNGramRowDimension {
                let valid = ngramType == DS4ModelProfile.bf16TensorType &&
                    dimensions.count == 2 &&
                    dimensions[0] == UInt64(rowDimension) &&
                    dimensions[1] >= UInt64(rowCount)
                profile.hasNativeQwenNGrams = valid
                if valid {
                    let (elements, overflow1) = dimensions[0].multipliedReportingOverflow(by: dimensions[1])
                    let (bytes, overflow2) = elements.multipliedReportingOverflow(by: 2)
                    if !overflow1 && !overflow2 {
                        profile.qwenNGramByteCount = bytes
                    }
                }
            } else {
                profile.hasNativeQwenNGrams = false
            }
            profile.routedExpertTypes = routedExpertTypes.isEmpty
                ? nil
                : routedExpertTypes
            // ds4 looks for the encoder only in a single-file Qwen4-35B-A3B.
            if profile.family == .qwen435B, splitCount == nil,
               let encoderStart = snapshot.qwenNGramAlignedEnd {
                profile.hasBuiltInQwenVision = encoderStart < snapshot.fileSize
            }
        }
        profile.hasVisualRouterBiases = profile.family == .deepSeek41 &&
            profile.blockCount.map { snapshot.visualRouterLayers.isSuperset(of: 0..<$0) } == true
        profile.modelFileSizeBytes = snapshot.fileSize
        profile.diskOnlyByteCount = snapshot.engramByteCount
        profile.usesTrellisExperts = snapshot.usesTrellisTensors
        if profile.isMistral5 {
            if let pattern = snapshot.strings["mistral5.hybrid_layer_pattern"] {
                profile.mistral5MoELayerCount = Self.mistral5MoELayerCount(from: pattern)
            }
            profile.hasBuiltInMistral5Vision = snapshot.hasBuiltInMistral5Vision
        }
        if profile.family == .deepSeek41 {
            profile.sourceRevision = snapshot.strings["general.source.revision"]
        }
        if profile.family == .deepSeek {
            let variant = snapshot.strings["deepseek4.checkpoint_variant"]
            let revision = snapshot.strings["general.source.revision"]
            profile.isFlashVisionExperimental =
                variant == DS4Checkpoint.flashVisionExperimentalVariant &&
                revision == DS4Checkpoint.flashVisionExperimentalRevision &&
                snapshot.bool("deepseek4.vision.sidecar_required") == true
        }
        return profile
    }

    private struct QwenSplitResult {
        var error: String?
        var routedExpertTypes: Set<UInt32>?
        var ngramDimensions: [UInt64]?
        var ngramType: UInt32?
    }

    /// Mirrors `model_open_qwen_split` in ds4.c: a three-part Qwen BF16 GGUF
    /// keeps the network weights in shards 1 and 2 and `per_layer_token_embd.weight`
    /// alone in shard 3.
    private func inspectQwenSplitShards(
        firstShard: Snapshot,
        splitCount: Int,
        splitNo: Int?
    ) -> QwenSplitResult {
        guard splitCount == 3 else {
            return QwenSplitResult(
                error: "Only single-file or three-part split Qwen GGUF models are supported."
            )
        }
        guard splitNo == 0, path.hasSuffix(Self.qwenSplitFirstSuffix) else {
            return QwenSplitResult(
                error: "Choose the first shard (\(Self.qwenSplitFirstSuffix)) of the three-part Qwen BF16 GGUF."
            )
        }
        let stem = String(path.dropLast(Self.qwenSplitFirstSuffix.count))
        let secondPath = stem + "-00002-of-00003.gguf"
        let thirdPath = stem + "-00003-of-00003.gguf"
        guard FileManager.default.isReadableRegularFile(atPath: secondPath),
              FileManager.default.isReadableRegularFile(atPath: thirdPath) else {
            return QwenSplitResult(
                error: "This three-part Qwen BF16 GGUF is missing sibling shards. Keep all three shard files in the same folder."
            )
        }
        guard let second = try? GGUFReader(path: secondPath).inspect(),
              let third = try? GGUFReader(path: thirdPath).inspect() else {
            return QwenSplitResult(
                error: "This three-part Qwen BF16 GGUF has unreadable or invalid sibling shards."
            )
        }
        guard second.positiveInteger("split.count") == 3,
              second.nonnegativeInteger("split.no") == 1,
              third.positiveInteger("split.count") == 3,
              third.nonnegativeInteger("split.no") == 2 else {
            return QwenSplitResult(
                error: "This three-part Qwen BF16 GGUF has inconsistent shard headers."
            )
        }
        if let expectedTensors = firstShard.positiveInteger("split.tensors.count") {
            let total = firstShard.tensorCount + second.tensorCount + third.tensorCount
            guard second.positiveInteger("split.tensors.count") == expectedTensors,
                  third.positiveInteger("split.tensors.count") == expectedTensors,
                  total == UInt64(expectedTensors) else {
                return QwenSplitResult(
                    error: "This three-part Qwen BF16 GGUF has inconsistent or incomplete shard headers."
                )
            }
        }
        guard third.tensorCount == 1, third.qwenNGramDimensions != nil else {
            return QwenSplitResult(
                error: "The third shard of this three-part Qwen BF16 GGUF does not contain the n-gram table."
            )
        }
        return QwenSplitResult(
            error: nil,
            routedExpertTypes: second.routedExpertTypes,
            ngramDimensions: third.qwenNGramDimensions,
            ngramType: third.qwenNGramType
        )
    }

    private static func derivedQwenNGramRowCount(from snapshot: Snapshot) -> Int? {
        guard let offsets = snapshot.integerArrays["qwen4exp.ple.head_offsets"],
              let sizes = snapshot.integerArrays["qwen4exp.ple.head_vocab_sizes"],
              !offsets.isEmpty, offsets.count == sizes.count
        else { return nil }
        var maxEnd: UInt64 = 0
        for (offset, size) in zip(offsets, sizes) {
            guard size > 0 else { return nil }
            let (end, overflow) = offset.addingReportingOverflow(size)
            guard !overflow else { return nil }
            if end > maxEnd { maxEnd = end }
        }
        guard maxEnd > 0, maxEnd <= UInt64(Int.max) else { return nil }
        return Int(maxEnd)
    }

    func visionProfile() throws -> DS4VisionProfile {
        let snapshot = try inspect()
        let architecture = snapshot.string("general.architecture")?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch architecture {
        case "glm5-next-vision":
            return DS4VisionProfile(kind: .glm53Flash, architecture: architecture, projectionDimension: nil)
        case "deepseek4-vision":
            let variant = snapshot.strings["deepseek4-vision.checkpoint_variant"]
            let rawRevision = snapshot.strings["general.source.revision"]
            switch variant {
            case "v4.1-flash":
                guard let rawRevision, !rawRevision.isEmpty else {
                    return DS4VisionProfile(kind: .incompatible, architecture: architecture, projectionDimension: nil)
                }
                return DS4VisionProfile(
                    kind: .deepSeek41,
                    architecture: architecture,
                    projectionDimension: snapshot.integer("deepseek4-vision.projection_length"),
                    sourceRevision: rawRevision
                )
            case DS4Checkpoint.flashVisionExperimentalVariant
                where rawRevision == DS4Checkpoint.flashVisionExperimentalRevision:
                return DS4VisionProfile(
                    kind: .deepSeekVision,
                    architecture: architecture,
                    projectionDimension: snapshot.integer("deepseek4-vision.projection_length"),
                    sourceRevision: rawRevision
                )
            default:
                return DS4VisionProfile(kind: .incompatible, architecture: architecture, projectionDimension: nil)
            }
        case "mistral5-vision":
            return DS4VisionProfile(
                kind: .mistral5,
                architecture: architecture,
                projectionDimension: snapshot.integer("mistral5.vision.projection_dim")
            )
        case "clip":
            guard snapshot.string("clip.projector_type")?.lowercased() == "qwen3vl_merger" else {
                return DS4VisionProfile(kind: .incompatible, architecture: architecture, projectionDimension: nil)
            }
            return DS4VisionProfile(
                kind: .qwen38,
                architecture: architecture,
                projectionDimension: snapshot.integer("clip.vision.projection_dim")
            )
        default:
            return DS4VisionProfile(kind: .incompatible, architecture: architecture, projectionDimension: nil)
        }
    }

    private struct Snapshot {
        var tensorCount: UInt64 = 0
        var strings: [String: String] = [:]
        var integers: [String: Int] = [:]
        var integerArrays: [String: [UInt64]] = [:]
        var booleans: [String: Bool] = [:]
        var qwenNGramDimensions: [UInt64]?
        var qwenNGramType: UInt32?
        var visualRouterLayers: Set<Int> = []
        var routedExpertTypes: Set<UInt32> = []
        /// File offset where the encoder of a Qwen4-35B-A3B GGUF would begin:
        /// just past the n-gram tensor, rounded up to the file's alignment.
        /// Nil without a BF16 n-gram tensor.
        var qwenNGramAlignedEnd: UInt64?
        var hasBuiltInMistral5Vision = false
        var usesTrellisTensors = false
        var fileSize: UInt64 = 0
        var engramByteCount: UInt64 = 0

        func string(_ key: String) -> String? {
            strings[key] ?? integers[key].map(String.init)
        }

        func integer(_ key: String) -> Int? { integers[key] }
        func bool(_ key: String) -> Bool? { booleans[key] }
        func positiveInteger(_ key: String) -> Int? {
            guard let value = integers[key], value > 0 else { return nil }
            return value
        }
        func nonnegativeInteger(_ key: String) -> Int? {
            guard let value = integers[key], value >= 0 else { return nil }
            return value
        }
    }

    private func inspect() throws -> Snapshot {
        guard try readUInt32() == 0x46554747 else { throw ReaderError.invalidFile }
        let version = try readUInt32()
        guard (2...3).contains(version) else { throw ReaderError.unsupportedVersion }
        let tensorCount = try readUInt64()
        guard tensorCount <= 10_000_000 else { throw ReaderError.valueTooLarge }
        let metadataCount = try readUInt64()
        guard metadataCount <= 1_000_000 else { throw ReaderError.invalidFile }
        var snapshot = Snapshot(tensorCount: tensorCount)

        for _ in 0..<metadataCount {
            let key = try readString()
            let type = try readUInt32()
            if Self.profileArrayMetadataKeys.contains(key),
               GGUFValueType(rawValue: type) == .array {
                if let values = try readUInt64ArrayIfSupported() {
                    snapshot.integerArrays[key] = values
                }
            } else if Self.profileMetadataKey(key) {
                switch GGUFValueType(rawValue: type) {
                case .string:
                    snapshot.strings[key] = try readString()
                case .uint8:
                    snapshot.integers[key] = Int(try readData(length: 1)[0])
                case .uint16:
                    snapshot.integers[key] = Int(try readUInt16())
                case .uint32:
                    snapshot.integers[key] = Int(try readUInt32())
                case .uint64:
                    let value = try readUInt64()
                    if value <= UInt64(Int.max) { snapshot.integers[key] = Int(value) }
                case .int8:
                    snapshot.integers[key] = Int(Int8(bitPattern: try readData(length: 1)[0]))
                case .int16:
                    snapshot.integers[key] = Int(Int16(bitPattern: try readUInt16()))
                case .int32:
                    snapshot.integers[key] = Int(Int32(bitPattern: try readUInt32()))
                case .int64:
                    let value = Int64(bitPattern: try readUInt64())
                    if value >= 0 { snapshot.integers[key] = Int(value) }
                case .bool:
                    snapshot.booleans[key] = try readData(length: 1)[0] != 0
                default:
                    try skipValue(type: type, depth: 0)
                }
            } else {
                try skipValue(type: type, depth: 0)
            }
        }

        var ngramRelativeOffset: UInt64?
        let isMistral5 = snapshot.string("general.architecture")?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "mistral5"
        var mistral5MaxTensorRelativeEnd: UInt64 = 0
        var mistral5TensorSizesValid = true
        for _ in 0..<tensorCount {
            let name = try readString()
            let dimensionCount = try readUInt32()
            guard dimensionCount <= 16 else { throw ReaderError.valueTooLarge }
            var dimensions: [UInt64] = []
            dimensions.reserveCapacity(Int(dimensionCount))
            for _ in 0..<dimensionCount { dimensions.append(try readUInt64()) }
            let tensorType = try readUInt32()
            let tensorOffset = try readUInt64()
            if DS4ModelProfile.trellisTensorTypes.contains(tensorType) {
                snapshot.usesTrellisTensors = true
            }
            if name.hasPrefix("blk."), name.hasSuffix(".engram_embd.weight"),
               let bytes = Self.tensorByteCount(type: tensorType, dimensions: dimensions),
               case let (total, false) = snapshot.engramByteCount.addingReportingOverflow(bytes) {
                snapshot.engramByteCount = total
            }
            if name == "per_layer_token_embd.weight" {
                snapshot.qwenNGramDimensions = dimensions
                snapshot.qwenNGramType = tensorType
                ngramRelativeOffset = tensorOffset
            }
            if isMistral5 && mistral5TensorSizesValid {
                if let bytes = Self.tensorByteCount(type: tensorType, dimensions: dimensions),
                   bytes > 0,
                   case let (end, false) = tensorOffset.addingReportingOverflow(bytes) {
                    if end > mistral5MaxTensorRelativeEnd {
                        mistral5MaxTensorRelativeEnd = end
                    }
                } else {
                    mistral5TensorSizesValid = false
                }
            }
            if name.hasPrefix("blk."), name.hasSuffix(".exp_probs_b_vl.bias") {
                let start = name.index(name.startIndex, offsetBy: 4)
                let end = name.index(name.endIndex, offsetBy: -".exp_probs_b_vl.bias".count)
                if let layer = Int(name[start..<end]) { snapshot.visualRouterLayers.insert(layer) }
            }
            if name.hasPrefix("blk."),
               Self.routedExpertSuffixes.contains(where: { name.hasSuffix($0) }) {
                snapshot.routedExpertTypes.insert(tensorType)
            }
        }
        snapshot.fileSize = fileSize
        let alignment = snapshot.positiveInteger("general.alignment").map(UInt64.init) ?? 32
        let dataStart = Self.alignedUp(offset, to: alignment)
        if isMistral5 && mistral5TensorSizesValid,
           case let (end, false) = dataStart.addingReportingOverflow(mistral5MaxTensorRelativeEnd) {
            let visionOffset = Self.alignedUp(end, to: 65_536)
            if visionOffset < fileSize, fileSize - visionOffset >= 4 {
                try handle.seek(toOffset: visionOffset)
                offset = visionOffset
                if (try? readUInt32()) == 0x46554747 {
                    snapshot.hasBuiltInMistral5Vision = true
                }
            }
        }
        if let relative = ngramRelativeOffset,
           let dimensions = snapshot.qwenNGramDimensions,
           snapshot.qwenNGramType == DS4ModelProfile.bf16TensorType {
            var bytes: UInt64? = 2
            for dimension in dimensions {
                bytes = bytes.flatMap { $0.multipliedReportingOverflow(by: dimension) }
                    .flatMap { $0.overflow ? nil : $0.partialValue }
            }
            if let bytes,
               case let (end, false) = dataStart.addingReportingOverflow(relative),
               case let (total, false) = end.addingReportingOverflow(bytes) {
                snapshot.qwenNGramAlignedEnd = Self.alignedUp(total, to: alignment)
            }
        }
        return snapshot
    }

    private static func mistral5MoELayerCount(from pattern: String) -> Int? {
        guard !pattern.isEmpty else { return nil }
        let bytes = Array(pattern.utf8)
        var pos = 0
        var moeCount = 0
        while pos < bytes.count {
            let ch = bytes[pos]
            if ch == UInt8(ascii: "M") || ch == UInt8(ascii: "*") {
                if pos + 1 < bytes.count && bytes[pos + 1] == UInt8(ascii: "E") {
                    moeCount += 1
                    pos += 2
                } else {
                    pos += 1
                }
            } else if ch == UInt8(ascii: "-") {
                pos += 1
            } else {
                return nil
            }
        }
        return moeCount
    }

    /// Mirrors `gguf_types` / `tensor_nbytes` in ds4.c.
    private static func tensorByteCount(type: UInt32, dimensions: [UInt64]) -> UInt64? {
        let blockInfo: (elements: UInt64, bytes: UInt64)
        switch type {
        case 0: blockInfo = (1, 4)        // f32
        case 1: blockInfo = (1, 2)        // f16
        case 2: blockInfo = (32, 18)      // q4_0
        case 3: blockInfo = (32, 20)      // q4_1
        case 6: blockInfo = (32, 22)      // q5_0
        case 7: blockInfo = (32, 24)      // q5_1
        case 8: blockInfo = (32, 34)      // q8_0
        case 9: blockInfo = (32, 40)      // q8_1
        case 10: blockInfo = (256, 84)    // q2_k
        case 11: blockInfo = (256, 110)   // q3_k
        case 12: blockInfo = (256, 144)   // q4_k
        case 13: blockInfo = (256, 176)   // q5_k
        case 14: blockInfo = (256, 210)   // q6_k
        case 15: blockInfo = (256, 292)   // q8_k
        case 16: blockInfo = (256, 66)    // iq2_xxs
        case 17: blockInfo = (256, 74)    // iq2_xs
        case 18: blockInfo = (256, 98)    // iq3_xxs
        case 19: blockInfo = (256, 110)   // iq1_s
        case 20: blockInfo = (256, 50)    // iq4_nl
        case 21: blockInfo = (256, 110)   // iq3_s
        case 22: blockInfo = (256, 82)    // iq2_s
        case 23: blockInfo = (256, 136)   // iq4_xs
        case 24: blockInfo = (1, 1)       // i8
        case 25: blockInfo = (1, 2)       // i16
        case 26: blockInfo = (1, 4)       // i32
        case 27: blockInfo = (1, 8)       // i64
        case 28: blockInfo = (1, 8)       // f64
        case 29: blockInfo = (256, 56)    // iq1_m
        case 30: blockInfo = (1, 2)       // bf16
        case 39: blockInfo = (32, 17)     // mxfp4
        case 128: blockInfo = (256, 66)   // tq2
        case 129: blockInfo = (256, 84)   // tq2_5
        default: return nil
        }
        var elements: UInt64 = 1
        for dimension in dimensions {
            let (product, overflow) = elements.multipliedReportingOverflow(by: dimension)
            guard !overflow else { return nil }
            elements = product
        }
        guard elements > 0 else { return 0 }
        let (sum, addOverflow) = elements.addingReportingOverflow(blockInfo.elements - 1)
        guard !addOverflow else { return nil }
        let blocks = sum / blockInfo.elements
        let (bytes, mulOverflow) = blocks.multipliedReportingOverflow(by: blockInfo.bytes)
        return mulOverflow ? nil : bytes
    }

    private static func alignedUp(_ value: UInt64, to alignment: UInt64) -> UInt64 {
        guard alignment > 1 else { return value }
        let (sum, overflow) = value.addingReportingOverflow(alignment - 1)
        return overflow ? UInt64.max : sum / alignment * alignment
    }

    private static let routedExpertSuffixes = [
        ".ffn_gate_exps.weight", ".ffn_up_exps.weight", ".ffn_down_exps.weight"
    ]

    private static let profileArrayMetadataKeys: Set<String> = [
        "qwen4exp.ple.head_offsets",
        "qwen4exp.ple.head_vocab_sizes"
    ]

    private static func profileMetadataKey(_ key: String) -> Bool {
        let exact: Set<String> = [
            "general.architecture", "general.version", "general.name", "general.basename",
            "general.source.revision", "deepseek4.checkpoint_variant",
            "deepseek4.vision.sidecar_required", "deepseek4-vision.checkpoint_variant",
            "deepseek4-vision.projection_length",
            "clip.projector_type", "clip.vision.projection_dim",
            "qwen4exp.ple.row_count", "qwen4exp.embedding_length_per_layer_input",
            "deepseek41.max_position_embeddings", "deepseek41.num_hidden_layers",
            "deepseek41.n_routed_experts", "deepseek41.hidden_size",
            "mistral5.hybrid_layer_pattern", "mistral5.vision.projection_dim",
            "split.count", "split.no", "split.tensors.count", "general.alignment"
        ]
        if exact.contains(key) { return true }
        return [
            ".context_length", ".block_count", ".expert_count",
            ".leading_dense_block_count", ".nextn_predict_layers", ".embedding_length"
        ].contains { key.hasSuffix($0) }
    }

    func architecture() throws -> String {
        guard try readUInt32() == 0x46554747 else { throw ReaderError.invalidFile }
        let version = try readUInt32()
        guard (2...3).contains(version) else { throw ReaderError.unsupportedVersion }
        _ = try readUInt64() // tensor count
        let metadataCount = try readUInt64()
        guard metadataCount <= 1_000_000 else { throw ReaderError.invalidFile }

        for _ in 0..<metadataCount {
            let key = try readString()
            let type = try readUInt32()
            if key == "general.architecture" && type == GGUFValueType.string.rawValue {
                return try readString()
            }
            try skipValue(type: type, depth: 0)
        }
        throw ReaderError.invalidFile
    }

    /// Mirrors ds4-server's support_model_detect without reading tensor data.
    /// GGUF tensor names and metadata are stored in the header, so this scans
    /// only the small index even when the selected main model is tens of GiB.
    func supportProfile() throws -> DS4SupportProfile {
        guard try readUInt32() == 0x46554747 else { throw ReaderError.invalidFile }
        let version = try readUInt32()
        guard (2...3).contains(version) else { throw ReaderError.unsupportedVersion }
        let tensorCount = try readUInt64()
        guard tensorCount <= 10_000_000 else { throw ReaderError.valueTooLarge }
        let metadataCount = try readUInt64()
        guard metadataCount <= 1_000_000 else { throw ReaderError.invalidFile }

        var architecture: String?
        var targetArchitecture: String?
        var checkpointVariant: String?
        var sourceRevision: String?
        for _ in 0..<metadataCount {
            let key = try readString()
            let type = try readUInt32()
            guard type == GGUFValueType.string.rawValue else {
                try skipValue(type: type, depth: 0)
                continue
            }
            switch key {
            case "general.architecture": architecture = try readString()
            case "dspark.target_architecture": targetArchitecture = try readString()
            case "deepseek4.checkpoint_variant": checkpointVariant = try readString()
            case "general.source.revision": sourceRevision = try readString()
            default: try skipValue(type: type, depth: 0)
            }
        }

        var tensorNames = Set<String>()
        var dsparkStages = Set<Int>()
        var hasMainProjection = false
        var hasMarkovHead = false
        var hasConfidenceHead = false

        for _ in 0..<tensorCount {
            let name = try readString()
            tensorNames.insert(name)
            if let stage = Self.mtpStage(in: name) {
                dsparkStages.insert(stage)
                hasMainProjection = hasMainProjection || name.contains(".main_proj.")
                hasMarkovHead = hasMarkovHead || name.contains(".markov_head.")
                hasConfidenceHead = hasConfidenceHead || name.contains(".confidence_head.")
            }

            let dimensionCount = try readUInt32()
            let dimensionBytes = UInt64(dimensionCount).multipliedReportingOverflow(by: 8)
            guard !dimensionBytes.overflow else { throw ReaderError.valueTooLarge }
            try skip(length: dimensionBytes.partialValue)
            _ = try readUInt32() // tensor type
            _ = try readUInt64() // data offset
        }

        if dsparkStages.count >= 3 && hasMainProjection && hasMarkovHead && hasConfidenceHead {
            return DS4SupportProfile(
                kind: .dspark,
                architecture: architecture,
                targetArchitecture: targetArchitecture,
                checkpointVariant: checkpointVariant,
                sourceRevision: sourceRevision
            )
        }

        let legacySignature: Set<String> = [
            "mtp.0.e_proj.weight",
            "mtp.0.h_proj.weight",
            "mtp.0.hc_head_base.weight"
        ]
        if legacySignature.isSubset(of: tensorNames) {
            return DS4SupportProfile(
                kind: .legacyMTP,
                architecture: architecture,
                targetArchitecture: targetArchitecture,
                checkpointVariant: checkpointVariant,
                sourceRevision: sourceRevision
            )
        }

        return DS4SupportProfile(kind: .notSupportModel, architecture: architecture)
    }

    private static func mtpStage(in name: String) -> Int? {
        guard name.hasPrefix("mtp.") else { return nil }
        let remainder = name.dropFirst(4)
        guard let separator = remainder.firstIndex(of: ".") else { return nil }
        return Int(remainder[..<separator])
    }

    private func readUInt64ArrayIfSupported() throws -> [UInt64]? {
        let elementType = try readUInt32()
        let count = try readUInt64()
        guard count <= 100_000_000 else { throw ReaderError.valueTooLarge }
        let valueType = GGUFValueType(rawValue: elementType)
        let supported: Bool
        switch valueType {
        case .uint32, .int32, .uint64, .int64:
            supported = count <= 64
        default:
            supported = false
        }
        guard supported, let valueType else {
            try skipArrayBody(elementType: elementType, count: count, depth: 0)
            return nil
        }
        var values: [UInt64] = []
        values.reserveCapacity(Int(count))
        var valid = true
        for _ in 0..<count {
            switch valueType {
            case .uint32:
                values.append(UInt64(try readUInt32()))
            case .int32:
                let signed = Int32(bitPattern: try readUInt32())
                if signed < 0 { valid = false } else { values.append(UInt64(signed)) }
            case .uint64:
                values.append(try readUInt64())
            case .int64:
                let signed = Int64(bitPattern: try readUInt64())
                if signed < 0 { valid = false } else { values.append(UInt64(signed)) }
            default:
                valid = false
            }
        }
        return valid ? values : nil
    }

    private func readString() throws -> String {
        let length = try readUInt64()
        guard length <= 1_048_576 else { throw ReaderError.valueTooLarge }
        let data = try readData(length: length)
        guard let string = String(data: data, encoding: .utf8) else {
            throw ReaderError.invalidString
        }
        return string
    }

    private func skipString() throws {
        let length = try readUInt64()
        try skip(length: length)
    }

    private func skipValue(type: UInt32, depth: Int) throws {
        guard depth < 32 else { throw ReaderError.invalidFile }
        guard let valueType = GGUFValueType(rawValue: type) else {
            throw ReaderError.unsupportedValue
        }
        switch valueType {
        case .uint8, .int8, .bool: try skip(length: 1)
        case .uint16, .int16: try skip(length: 2)
        case .uint32, .int32, .float32: try skip(length: 4)
        case .uint64, .int64, .float64: try skip(length: 8)
        case .string: try skipString()
        case .array:
            let elementType = try readUInt32()
            let count = try readUInt64()
            guard count <= 100_000_000 else { throw ReaderError.valueTooLarge }
            try skipArrayBody(elementType: elementType, count: count, depth: depth)
        }
    }

    private func skipArrayBody(elementType: UInt32, count: UInt64, depth: Int) throws {
        if let elementSize = fixedWidth(for: elementType) {
            let bytes = count.multipliedReportingOverflow(by: elementSize)
            guard !bytes.overflow else { throw ReaderError.valueTooLarge }
            try skip(length: bytes.partialValue)
        } else {
            for _ in 0..<count {
                try skipValue(type: elementType, depth: depth + 1)
            }
        }
    }

    private func fixedWidth(for type: UInt32) -> UInt64? {
        switch GGUFValueType(rawValue: type) {
        case .uint8, .int8, .bool: return 1
        case .uint16, .int16: return 2
        case .uint32, .int32, .float32: return 4
        case .uint64, .int64, .float64: return 8
        default: return nil
        }
    }

    private func readUInt32() throws -> UInt32 {
        let bytes = try readData(length: 4)
        return UInt32(bytes[0]) |
            (UInt32(bytes[1]) << 8) |
            (UInt32(bytes[2]) << 16) |
            (UInt32(bytes[3]) << 24)
    }

    private func readUInt16() throws -> UInt16 {
        let bytes = try readData(length: 2)
        return UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
    }

    private func readUInt64() throws -> UInt64 {
        let bytes = try readData(length: 8)
        return bytes.enumerated().reduce(UInt64(0)) { value, item in
            value | (UInt64(item.element) << UInt64(item.offset * 8))
        }
    }

    private func readData(length: UInt64) throws -> Data {
        guard length <= fileSize - min(offset, fileSize), length <= UInt64(Int.max) else {
            throw ReaderError.truncated
        }
        let data = try handle.read(upToCount: Int(length)) ?? Data()
        guard data.count == Int(length) else { throw ReaderError.truncated }
        offset += length
        return data
    }

    private func skip(length: UInt64) throws {
        guard length <= fileSize - min(offset, fileSize) else { throw ReaderError.truncated }
        try handle.seek(toOffset: offset + length)
        offset += length
    }

    private enum ReaderError: Error {
        case invalidFile
        case unsupportedVersion
        case unsupportedValue
        case invalidString
        case valueTooLarge
        case truncated
    }

    private enum GGUFValueType: UInt32 {
        case uint8 = 0
        case int8 = 1
        case uint16 = 2
        case int16 = 3
        case uint32 = 4
        case int32 = 5
        case float32 = 6
        case bool = 7
        case string = 8
        case array = 9
        case uint64 = 10
        case int64 = 11
        case float64 = 12
    }
}
