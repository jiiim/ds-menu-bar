// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The ds4-server executable a launch runs and the GPU it runs on.
///
/// The executable's capabilities are read from the file itself rather than
/// inferred from a reviewed ds4 commit: users update ds4-server and the app
/// independently, and the file at a path can be rebuilt between launches.
/// Each property records whether the file contains a string found only in
/// builds with that capability; BF16 streaming shares the built-in vision
/// string because its commit added none. A 3 MB ds4-server scans in a few
/// milliseconds.
struct DS4LaunchTarget: Equatable, Sendable {
    var gpuIsM4: Bool
    /// ds4 compares the device name with "Apple M4" once antirez/ds4#1184
    /// gives M4 its own Qwen kernel defaults.
    var serverHasM4QwenDefaults: Bool
    /// The Qwen kernels ds4 runs on M2 to M4 since antirez/ds4#1056, which it
    /// calls its legacy tuning. Some of the overrides measured before them
    /// would switch them off.
    var serverHasLegacyM4QwenKernels: Bool
    /// Qwen routed-expert streaming from SSD, also from antirez/ds4#1056.
    var serverStreamsQwenExperts: Bool
    /// `--ngrams-in-ram`, which preloads the Qwen BF16 n-gram table into host
    /// RAM instead of reading selected rows from disk.
    var serverSupportsQwenNGramsInRAM: Bool = false
    /// Whether an inspected `ds4-server` executable supports Qwen4-35B-A3B.
    /// `nil` when no executable has been inspected (for example `.unknown` or
    /// an unreadable file, which server validation already refuses).
    var serverSupportsQwen435B: Bool? = nil
    /// Metal streams Qwen BF16 routed experts from SSD. Earlier servers refuse
    /// `--ssd-streaming` for them.
    var serverStreamsQwenBF16Experts: Bool = false
    /// ds4-server loads the vision encoder stored after the language model in
    /// a Qwen4-35B-A3B GGUF, so the model needs no `--vision` file.
    var serverLoadsBuiltInQwenVision: Bool = false
    /// Older ds4-server builds pin every DeepSeek V4.1 Flash vision sidecar
    /// to the original checkpoint's source revision instead of matching the
    /// language GGUF's `general.source.revision`.
    var serverPinsDeepSeek41VisionRevision: Bool = false
    /// Whether an inspected `ds4-server` executable supports Mistral 5.
    /// `nil` when no executable has been inspected.
    var serverSupportsMistral5: Bool? = nil
    /// ds4-server loads the vision encoder appended after the language model
    /// in a Mistral 5 GGUF, so the model needs no `--vision` file.
    var serverLoadsBuiltInMistral5Vision: Bool = false
    /// Whether an inspected `ds4-server` executable supports two-bit trellis
    /// (`TQ2` / `TQ2_5`) routed experts. `nil` when no executable has been
    /// inspected.
    var serverSupportsTrellis: Bool? = nil

    /// Nothing inspected: no M4 overrides, no Qwen SSD streaming, no Qwen
    /// n-gram preloading, and Qwen4-35B support unknown.
    static let unknown = Self(
        gpuIsM4: false,
        serverHasM4QwenDefaults: false,
        serverHasLegacyM4QwenKernels: false,
        serverStreamsQwenExperts: false,
        serverSupportsQwenNGramsInRAM: false,
        serverSupportsQwen435B: nil
    )

    static let m4QwenDefaultsMarker = Data("Apple M4\u{0}".utf8)
    /// Strings #1056 added: the kernels that `DS4_QWEN4_MOE_MV_SPECIALIZE` and
    /// `DS4_QWEN4_HC_MIX_PREFETCH` turn off, and the device its policy names.
    /// Any one is enough: a build reading as older takes the overrides that
    /// slow MTP on these kernels, so a single upstream rename must not do that.
    static let legacyM4QwenKernelMarkers = [
        Data("kernel_qwen4_moe_mid_iq2_nr1".utf8),
        Data("kernel_qwen4_moe_down_q2k".utf8),
        Data("kernel_qwen4_hc_gate_mix_f16_reuse".utf8),
        Data("Apple M1 Max\u{0}".utf8),
    ]
    static let qwenExpertStreamingMarker = Data("ds4: Qwen SSD".utf8)
    static let qwenNGramsInRAMMarker = Data("--ngrams-in-ram\u{0}".utf8)
    static let qwen435BMarker = Data("Qwen4-35B-A3B\u{0}".utf8)
    /// The `--vision` help text that names the built-in encoder. The encoder
    /// arrived with this text. BF16 streaming came two upstream commits
    /// later and added no string of its own, so this text stands in for it:
    /// a build from the two commits between them reads as streaming BF16
    /// and fails at launch with ds4's own error.
    static let qwenBuiltInVisionMarker = Data("override the one built into Qwen4-35B".utf8)
    /// The original DeepSeek V4.1 Flash source revision literal that older
    /// ds4-server builds embed. Current builds compare the language and
    /// vision GGUFs' `general.source.revision` and carry no such literal.
    static let deepSeek41PinnedVisionRevisionMarker =
        Data("\(DS4Checkpoint.deepSeek41OriginalVisionRevision)\u{0}".utf8)
    static let mistral5Marker = Data("Mistral 5 Nano\u{0}".utf8)
    static let mistral5BuiltInVisionMarker = Data("invalid built-in Mistral 5 vision encoder\u{0}".utf8)
    /// Strings present in ds4-server builds that support two-bit trellis
    /// (`TQ2` / `TQ2_5`) routed experts: the `gguf_types` name for type 129
    /// and the trellis pair-validation diagnostic. Matching either keeps
    /// detection resilient to future error-message rewording.
    static let trellisMarkers = [
        Data("tq2_5\u{0}".utf8),
        Data("expected TQ2 gate/up with TQ2_5 down\u{0}".utf8),
    ]

    /// Returns a validation error when an inspected ds4-server executable is
    /// known not to support `modelProfile`, or `nil` when compatible or when
    /// no executable was inspected.
    func compatibilityError(for modelProfile: DS4ModelProfile) -> String? {
        if modelProfile.family == .qwen435B, serverSupportsQwen435B == false {
            return "This ds4-server does not support \(modelProfile.displayName); update ds4-server or choose another model"
        }
        if modelProfile.isMistral5, serverSupportsMistral5 == false {
            return "This ds4-server does not support \(modelProfile.displayName); update ds4-server or choose another model"
        }
        if modelProfile.usesTrellisExperts, serverSupportsTrellis == false {
            return "This ds4-server does not support TQ2 \(modelProfile.displayName) models; update ds4-server or choose another model"
        }
        return nil
    }

    /// An unreadable executable reads as having none of these; the launch
    /// fails on it either way.
    static func inspecting(
        serverPath path: String,
        gpuIsM4: Bool = DS4M4QwenTuning.gpuIsM4
    ) -> Self {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else {
            return Self(
                gpuIsM4: gpuIsM4,
                serverHasM4QwenDefaults: false,
                serverHasLegacyM4QwenKernels: false,
                serverStreamsQwenExperts: false,
                serverSupportsQwenNGramsInRAM: false,
                serverSupportsQwen435B: nil
            )
        }
        let hasBuiltInVisionText = data.range(of: qwenBuiltInVisionMarker) != nil
        return Self(
            gpuIsM4: gpuIsM4,
            serverHasM4QwenDefaults: data.range(of: m4QwenDefaultsMarker) != nil,
            serverHasLegacyM4QwenKernels: legacyM4QwenKernelMarkers.contains { data.range(of: $0) != nil },
            serverStreamsQwenExperts: data.range(of: qwenExpertStreamingMarker) != nil,
            serverSupportsQwenNGramsInRAM: data.range(of: qwenNGramsInRAMMarker) != nil,
            serverSupportsQwen435B: data.range(of: qwen435BMarker) != nil,
            serverStreamsQwenBF16Experts: hasBuiltInVisionText,
            serverLoadsBuiltInQwenVision: hasBuiltInVisionText,
            serverPinsDeepSeek41VisionRevision: data.range(of: deepSeek41PinnedVisionRevisionMarker) != nil,
            serverSupportsMistral5: data.range(of: mistral5Marker) != nil,
            serverLoadsBuiltInMistral5Vision: data.range(of: mistral5BuiltInVisionMarker) != nil,
            serverSupportsTrellis: trellisMarkers.contains { data.range(of: $0) != nil }
        )
    }
}
