// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings pane bodies
//
// The per-pane Forms and the row builders they share. Split from the view's
// state machine so each file has one job: this one renders, SettingsWindow.swift
// decides.

extension SettingsView {
    // MARK: Panes

    var generalPane: some View {
        Form {
            paneIntro(
                "DS Menu Bar",
                "Configure the local Apple silicon Metal server managed by this app."
            )

            Section("Application") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                    .help("Changes take effect immediately.")
                Toggle(
                    "Show Prefill and Generation speeds in menu bar",
                    isOn: performanceDisplayBinding
                )
                .help("Displays P for Prefill and G for Generation token rates.")
                Toggle(
                    "Keep Mac awake while the server is running",
                    isOn: keepAwakeBinding
                )
                .help(
                    "Only when connected to a power adapter. The display still "
                    + "sleeps, and closing the lid or sleeping from the Apple "
                    + "menu still sleeps the Mac."
                )
                Toggle(
                    "Confirm before quitting while the server is active",
                    isOn: quitConfirmationBinding
                )
                .help(
                    "Asks before quitting when ds4-server is starting, running, "
                    + "or restarting. Quitting stops the server and interrupts "
                    + "connected clients."
                )
                Toggle(
                    "Restart the server automatically after a crash or if it stops responding",
                    isOn: autoRestartBinding
                )
                .help(
                    "One automatic restart per incident. If it stops again "
                    + "before it has been healthy for five minutes, it stays "
                    + "stopped and reports the problem."
                )
                LabeledContent("Platform") {
                    Text("macOS • Apple silicon • Metal")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Command preview") {
                Text(DS4ServerCommand.preview(
                    configuration: draft,
                    modelProfile: modelProfile,
                    supportProfile: supportProfile,
                    visionProfile: visionProfile,
                    target: launchTarget
                ))
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    // Selectable text here goes blank after the selection
                    // loses focus, so the command is copied whole instead.
                    .contextMenu {
                        Button("Copy Command") { copyCommandPreview() }
                    }
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Button("Restore All Tuning Defaults", role: .destructive) {
                        draft = draft.restoringTuningDefaults(
                            for: modelProfile,
                            saved: server.configurationSnapshot()
                        )
                        showNotice("Tuning defaults restored for \(modelProfile.displayName) in this draft. Apply to use them.")
                    }
                    Text("Restores tuning and feature settings for the selected model while preserving its model paths and the app's General, Server, and Diagnostics settings. Changes take effect only after Apply.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var modelPane: some View {
        Form {
            paneIntro(
                "Model",
                "Choose the executable and main GGUF for one local Metal ds4-server on this Mac."
            )

            Section("Files") {
                pathRow(
                    "ds4-server",
                    field: .server,
                    errorKey: .serverPath,
                    help: "The ds4-server executable"
                )
                pathRow("Model", field: .model, errorKey: .modelPath, help: "The main GGUF model")
            }

            Section("Detected model") {
                LabeledContent("Type") {
                    Text(modelProfile.displayName)
                        .foregroundStyle(modelProfile.isKnown ? Color.secondary : Color.orange)
                }
                if let architecture = modelProfile.architecture {
                    LabeledContent("GGUF architecture") {
                        Text(architecture).font(.system(.body, design: .monospaced))
                    }
                }
                if modelProfile.isSupportArtifact {
                    Label("\(modelProfile.displayName) is not a main model. Choose the main model GGUF here and use this file in its appropriate settings pane.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else if !modelProfile.isKnown {
                    Label("Model-specific options are unavailable until the GGUF architecture is recognized. Common server options remain usable.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                residentMemoryWarningLabel
                if modelProfile.usesBuiltInVision(on: launchTarget) {
                    LabeledContent("Vision encoder") {
                        Text("Included in model").foregroundStyle(.secondary)
                    }
                    if modelProfile.isQwen {
                        integerRow(
                            "Maximum image tokens",
                            value: $draft.qwenImageMaxTokens,
                            errorKey: .qwenImageMaxTokens,
                            note: "DS4_QWEN4_IMAGE_MAX_TOKENS controls the Qwen vision resize budget."
                        )
                    }
                } else if modelProfile.supportsVision {
                    Toggle("Use vision encoder", isOn: $draft.visionEnabled)
                    pathRow("Vision encoder", field: .vision, errorKey: .visionPath, help: visionHelp)
                    if modelProfile.isQwen && draft.visionEnabled {
                        integerRow(
                            "Maximum image tokens",
                            value: $draft.qwenImageMaxTokens,
                            errorKey: .qwenImageMaxTokens,
                            note: "DS4_QWEN4_IMAGE_MAX_TOKENS controls the Qwen vision resize budget."
                        )
                    }
                }
                if modelProfile.isQwen {
                    LabeledContent("Original BF16 n-grams") {
                        Text(modelProfile.hasNativeQwenNGrams == true ? "Included in model" : "Not detected")
                            .foregroundStyle(modelProfile.hasNativeQwenNGrams == true ? Color.secondary : Color.orange)
                    }
                    Text(modelProfile.hasNativeQwenNGrams == true
                         ? "Current ds4 reads the n-gram table directly from the GGUF by default, or preloads it into host RAM when enabled in Performance. Keep the model on a fast local SSD."
                         : "ds4-server will validate the selected Qwen GGUF when it starts.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if modelProfile.family == .deepSeek41 {
                    Text("Engram is included in the main GGUF and remains disk backed. Keep the model on a fast local SSD.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Working directory") {
                Text("The server runs with the executable's directory as its working directory. Relative vision and MTP paths resolve from there.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var serverPane: some View {
        Form {
            paneIntro(
                "Server",
                "Configure the local HTTP endpoint and how many independent clients can be resident."
            )

            Section("HTTP endpoint") {
                textRow("Host", text: $draft.host, errorKey: .host)
                integerRow("Port", value: $draft.port, errorKey: .port, grouped: false)
                Toggle("Allow browser clients (CORS)", isOn: $draft.corsEnabled)
            }

            Section("Requests") {
                integerRow(
                    "Default output tokens",
                    value: $draft.defaultTokens,
                    errorKey: .defaultTokens,
                    note: "0 uses ds4-server's default."
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: {
                    quantumRowReserve.defaultTokensFrame = $0
                }
                integerRow(
                    "Resident sessions",
                    value: $draft.batchedSessions,
                    errorKey: .batchedSessions,
                    note: "0 disables session batching. Each session keeps its own caches, so more sessions multiply context memory; supported models share one prefill workspace."
                )
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: {
                    quantumRowReserve.residentSessionsTop = $0
                }
                // The window keeps room for this row while it is hidden, so
                // typing a session count shows it without a resize. The copy
                // measures that room at the row's real width.
                .background(alignment: .top) {
                    mixedPrefillQuantumRow
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            quantumRowReserve.contentHeight = $0
                        }
                        .hidden()
                        .disabled(true)
                        .accessibilityHidden(true)
                }
                if draft.batchedSessions > 0 {
                    mixedPrefillQuantumRow
                }
                if canBatchEmbeddedMTP {
                    Text(usesExactMTPSampling
                         ? "With batching and exact sampling, ds4-server speculates only on greedy requests (temperature 0), across at most \(ServerConfiguration.Config.maxBatchedEmbeddedMTPDecodeWidth) sessions decoding at once (and one session at a time beyond that). Sampled requests (temperature > 0) run without MTP."
                         : "With batching, ds4-server speculates across at most \(ServerConfiguration.Config.maxBatchedEmbeddedMTPDecodeWidth) sessions decoding at once. MTP still applies beyond that, one session at a time.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var mixedPrefillQuantumRow: some View {
        integerRow(
            "Mixed prefill quantum",
            value: $draft.mixedPrefillQuantum,
            errorKey: .mixedPrefillQuantum,
            note: "The amount of prompt work allowed between active generations."
        )
    }

    var performancePane: some View {
        Form {
            paneIntro(
                "Performance",
                "Tune the unified memory, local SSD use, throughput, and sustained power of this Mac."
            )

            Section("Context") {
                if modelProfile.isQwen {
                    Picker("Qwen YaRN extension", selection: $draft.qwenYarnFactor) {
                        ForEach(QwenYarnFactor.allCases, id: \.self) { factor in
                            Text(factor.title).tag(factor)
                        }
                    }
                    let nativeContext = (modelProfile.contextLength
                        ?? (modelProfile.family == .qwen435B ? 1_048_576 : 262_144)).groupedText
                    Text("DS4_QWEN4_YARN_FACTOR extends the native \(nativeContext)-token context. It can reduce quality on shorter prompts.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                integerRow(
                    "Context size",
                    value: $draft.ctxSize,
                    errorKey: .ctxSize,
                    note: "Larger contexts require more memory. Think Max requires at least 393,216 tokens."
                )
                if let warning = modelProfile.contextMemoryWarning(
                    ctxSize: draft.ctxSize,
                    prefillChunk: draft.prefillChunk,
                    ssdStreamingEnabled: draft.ssdStreamingEnabled,
                    target: launchTarget
                ) {
                    memoryWarningLabel(warning)
                }
                if modelProfile.supportsManualPrefill {
                    integerRow(
                        "Prefill chunk",
                        value: $draft.prefillChunk,
                        errorKey: .prefillChunk,
                        note: "0 uses the model/backend default."
                    )
                } else {
                    LabeledContent("Prefill chunk") { Text("Automatic").foregroundStyle(.secondary) }
                    Text("The selected model's Metal graph chooses its prefill capacity.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Metal") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("GPU power limit") {
                        if modelProfile.requiresFullPower {
                            HStack(spacing: 10) {
                                Text("100% required").foregroundStyle(.secondary)
                                if draft.powerPercent != 100 {
                                    Button("Set to 100%") { draft.powerPercent = 100 }
                                }
                            }
                        } else {
                            let constraint = draft.integerConstraint(for: .powerPercent, modelProfile: modelProfile)
                            HStack(spacing: 10) {
                                Slider(
                                    value: powerBinding,
                                    in: Double(constraint?.minimum ?? 1)...Double(constraint?.maximum ?? 100),
                                    step: Double(constraint?.step ?? 1)
                                )
                                    .frame(minWidth: 180)
                                Text("\(draft.powerPercent)%")
                                    .monospacedDigit()
                                    .frame(width: 42, alignment: .trailing)
                            }
                        }
                    }
                    if let error = validationErrors[.powerPercent] {
                        validationLabel(error, for: .powerPercent)
                    }
                }
                integerRow(
                    "CPU helper threads",
                    value: $draft.threads,
                    errorKey: .threads,
                    note: "0 uses automatic behavior. This affects host-side/reference work, not Metal shader parallelism."
                )
                Toggle("Warm model weights at startup", isOn: $draft.warmWeights)
                Toggle("Prefer exact kernels", isOn: $draft.quality)
                if modelProfile.isQwen {
                    VStack(alignment: .leading, spacing: 4) {
                        if modelProfile.supportsQwenNGramsInRAM(on: launchTarget) {
                            Toggle("Preload BF16 n-grams into host RAM", isOn: $draft.qwenNGramsInRAM)
                        } else {
                            LabeledContent("Preload BF16 n-grams into host RAM") {
                                Text(!launchTarget.serverSupportsQwenNGramsInRAM
                                     ? "Unavailable with this ds4-server"
                                     : "Unavailable for this GGUF")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(qwenNGramsInRAMHelp)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let error = validationErrors[.qwenNGramsInRAM] {
                            validationLabel(error, for: .qwenNGramsInRAM)
                        }
                        if !modelProfile.supportsQwenNGramsInRAM(on: launchTarget) && draft.qwenNGramsInRAM {
                            Button("Turn Off N-Gram Preloading") { draft.qwenNGramsInRAM = false }
                        }
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    if modelProfile.supportsSSDStreaming(on: launchTarget) {
                        Toggle("Use SSD-backed model streaming", isOn: $draft.ssdStreamingEnabled)
                    } else {
                        LabeledContent("SSD-backed model streaming") {
                            Text(ssdStreamingUnavailableReason)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(modelProfile.isFullGLM
                         ? "Automatic SSD streaming is the recommended starting point for full GLM on a 128 GB Mac. Context and expert caches share unified memory with macOS and other processes."
                         : "SSD streaming uses this Mac's local storage for models that do not fit comfortably in available unified memory.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let error = validationErrors[.ssdStreamingEnabled] {
                        validationLabel(error, for: .ssdStreamingEnabled)
                    }
                }
                residentMemoryWarningLabel
                if !modelProfile.supportsSSDStreaming(on: launchTarget) && draft.ssdStreamingEnabled {
                    Button("Turn Off SSD Streaming") { draft.ssdStreamingEnabled = false }
                }
                if draft.ssdStreamingEnabled {
                    if !modelProfile.fillsSSDExpertCacheOnDemand {
                        Toggle("Skip the default expert-cache preload", isOn: $draft.ssdStreamingCold)
                    }
                    numericTextRow(
                        "Expert cache override",
                        text: $draft.ssdStreamingCacheExperts,
                        errorKey: .ssdStreamingCacheExperts,
                        note: ssdCacheHelp
                    )
                    if modelProfile.isFullGLM {
                        integerRow(
                            "Full resident layers",
                            value: $draft.ssdStreamingFullLayers,
                            errorKey: .ssdStreamingFullLayers,
                            note: "-1 uses Automatic; 0 disables full-layer residency."
                        )
                    }
                    if !modelProfile.fillsSSDExpertCacheOnDemand {
                        integerRow(
                            "Preloaded experts",
                            value: $draft.ssdStreamingPreloadExperts,
                            errorKey: .ssdStreamingPreloadExperts,
                            note: "0 uses Automatic."
                        )
                    }
                }
            } header: {
                Text("SSD streaming")
            }
        }
    }

    var kvCachePane: some View {
        Form {
            paneIntro(
                "KV Cache",
                "Disk KV checkpoints let later prompts and restarted sessions reuse compatible prefixes."
            )

            Section("Disk cache") {
                Toggle("Enable disk KV cache", isOn: $draft.kvDiskEnabled)
                if draft.kvDiskEnabled {
                    pathRow("Cache directory", field: .kvDiskDirectory, errorKey: .kvDiskDir, help: "DS Menu Bar creates this private directory if needed")
                    integerRow("Disk budget (MB)", value: $draft.kvDiskSpaceMB, errorKey: .kvDiskSpaceMB)
                }
            }

            if draft.kvDiskEnabled {
                Section("Checkpoint policy") {
                    integerRow(
                        "Minimum cache tokens",
                        value: $draft.kvCacheMinTokens,
                        errorKey: .kvCacheMinTokens,
                        note: "Checkpoints shorter than this are not saved or loaded."
                    )
                    integerRow(
                        "Cold-cache maximum tokens",
                        value: $draft.kvCacheColdMaxTokens,
                        errorKey: .kvCacheColdMaxTokens,
                        note: "0 disables cold first-prompt saves; otherwise it must be at least the minimum."
                    )
                    integerRow(
                        "Continued interval tokens",
                        value: $draft.kvCacheContinuedIntervalTokens,
                        errorKey: .kvCacheContinuedIntervalTokens,
                        note: "0 disables aligned continued-frontier saves."
                    )
                    integerRow(
                        "Boundary trim tokens",
                        value: $draft.kvCacheBoundaryTrimTokens,
                        errorKey: .kvCacheBoundaryTrimTokens
                    )
                    integerRow(
                        "Boundary alignment tokens",
                        value: $draft.kvCacheBoundaryAlignTokens,
                        errorKey: .kvCacheBoundaryAlignTokens,
                        note: "0 disables boundary alignment."
                    )
                }

                Section("Compatibility") {
                    Toggle("Reject checkpoints from a different quantization", isOn: $draft.kvCacheRejectDifferentQuant)
                    Toggle("Disable exact DSML tool replay", isOn: $draft.disableExactDSMLToolReplay)
                    integerRow(
                        "Tool-memory limit",
                        value: $draft.toolMemoryMaxIDs,
                        errorKey: .toolMemoryMaxIDs,
                        note: "Maximum exact tool-call IDs retained in memory."
                    )
                }
            }
        }
    }

    var mtpPane: some View {
        Form {
            paneIntro(
                "MTP",
                "MTP is optional speculative decoding. The available controls follow the selected GGUF's capabilities."
            )

            if modelProfile.supportsEmbeddedMTP {
                Section("Embedded MTP") {
                    Toggle("Enable embedded MTP", isOn: embeddedMTPBinding)
                    if draft.mtpMode == .embedded {
                        Text(embeddedMTPDraftDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if modelProfile.isQwen {
                            Picker("Draft depth", selection: $draft.qwenMTPDepth) {
                                ForEach(QwenMTPDepth.allCases, id: \.self) { depth in
                                    Text(depth.title).tag(depth)
                                }
                            }
                            Text(usesExactMTPSampling
                                 ? "Sets DS4_QWEN4_MTP_DEPTH to 0, 2, or 3 for greedy requests (temperature 0). With exact sampling, sampled requests (temperature > 0) always use one draft token."
                                 : "Sets DS4_QWEN4_MTP_DEPTH to 0, 2, or 3. Automatic selects one or two draft tokens from recent acceptance.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Record MTP timing", isOn: $draft.mtpTiming)
                        if modelProfile.alwaysUsesExactMTPSampling {
                            VStack(alignment: .leading, spacing: 4) {
                                LabeledContent("Use exact sampling") {
                                    Text("Always enabled")
                                        .foregroundStyle(.secondary)
                                }
                                Text("\(modelProfile.displayName) always uses exact sampling with embedded MTP.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Toggle("Use exact sampling", isOn: $draft.mtpExactSampling)
                        }
                    }
                }
            } else if modelProfile.supportsExternalMTP || modelProfile.supportsDSpark {
                Section("Speculative decoding") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Mode", selection: mtpModeBinding) {
                            Text(MTPMode.off.title).tag(MTPMode.off)
                            Text(MTPMode.dspark.title).tag(MTPMode.dspark)
                            if modelProfile.supportsExternalMTP || draft.mtpMode == .external {
                                Text(MTPMode.external.title).tag(MTPMode.external)
                            }
                        }
                        if let error = validationErrors[.mtpMode] {
                            validationLabel(error, for: .mtpMode)
                        }
                    }
                    if draft.mtpMode == .external {
                        pathRow("Legacy MTP model", field: .mtp, errorKey: .mtpPath, help: "A legacy DeepSeek MTP support GGUF")
                        supportModelStatus(expected: .legacyMTP)
                        mtpDraftRows
                    } else if draft.mtpMode == .dspark {
                        pathRow("DSpark model", field: .mtp, errorKey: .mtpPath, help: "The DSpark support GGUF")
                        supportModelStatus(expected: .dspark)
                        Toggle("Automatic confidence threshold", isOn: dsparkAutomaticConfidenceBinding)
                        if draft.dsparkConfidence == nil {
                            Text("ds4-server selects 0.6 for greedy decoding and 0.8 for stochastic exact sampling.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            decimalRow(
                                "Confidence threshold",
                                value: dsparkConfidenceBinding,
                                errorKey: .dsparkConfidence,
                                note: "An explicit override from 0 through 1."
                            )
                        }
                        Toggle("Use exact sampling", isOn: $draft.mtpExactSampling)
                        Toggle("Strict DSpark mode", isOn: $draft.dsparkStrict)
                        if modelProfile.supportsDSparkWithSSDStreaming && draft.ssdStreamingEnabled {
                            Text("V4.1 keeps the DSpark model resident while target experts stream from SSD. Allow about 8 GiB beyond the main model cache.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Section("Speculative decoding") {
                    Label(modelProfile.isSupportArtifact
                          ? "This is a support GGUF and cannot be used as the main model."
                          : modelProfile.isKnown
                            ? "MTP is unavailable for \(modelProfile.displayName)."
                            : "MTP controls are unavailable because this GGUF model type is not recognized by DS Menu Bar.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(modelProfile.isSupportArtifact ? Color.red : Color.orange)
                    if let error = validationErrors[.mtpMode] {
                        validationLabel(error, for: .mtpMode)
                    }
                }
            }

            if hasBatchedMTPConflict {
                Section {
                    Label("Set Resident sessions to 0 in the Server pane, or turn MTP off — this model cannot use both.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    var usesExactMTPSampling: Bool {
        modelProfile.alwaysUsesExactMTPSampling || draft.mtpExactSampling
    }

    var embeddedMTPDraftDescription: String {
        if modelProfile.isQwen {
            return usesExactMTPSampling
                ? "Qwen supports one or two embedded draft tokens on greedy requests, and one draft token when sampling with exact sampling. --mtp-draft controls legacy external MTP."
                : "Qwen supports one or two embedded draft tokens. --mtp-draft controls legacy external MTP."
        }
        if modelProfile.isMistral5 {
            return "Mistral 5 uses its built-in one-token MTP predictor. --mtp-draft controls legacy external MTP."
        }
        return "GLM uses its fixed built-in MTP cycle. --mtp-draft controls legacy external MTP."
    }

    var hasBatchedMTPConflict: Bool {
        draft.hasBatchedSessionMTPConflict(modelProfile: modelProfile)
    }

    /// Embedded MTP on a model that can batch it, so the decode-width cap can
    /// apply. The note hangs on this rather than on the typed session count,
    /// so typing does not change the pane's height.
    var canBatchEmbeddedMTP: Bool {
        draft.mtpMode == .embedded && modelProfile.supportsBatchedEmbeddedMTP
    }

    @ViewBuilder
    var mtpDraftRows: some View {
        let constraint = draft.integerConstraint(for: .mtpDraft, modelProfile: modelProfile)
        let values = (constraint?.minimum ?? DS4ConfigurationLimits.minMTPDraft)...(constraint?.maximum ?? DS4ConfigurationLimits.maxMTPDraft)
        LabeledContent("Draft tokens") {
            Picker("Draft tokens", selection: $draft.mtpDraft) {
                ForEach(values, id: \.self) { value in
                    Text("\(value)").tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 100)
        }
        if let constraint {
            Text("Valid range: \(constraint.minimum.groupedText)–\(constraint.maximum.groupedText)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        decimalRow(
            "Confidence margin",
            value: $draft.mtpMargin,
            errorKey: .mtpMargin,
            note: "0 disables the confidence margin; the server accepts 0 through 1,000."
        )
    }

    var diagnosticsPane: some View {
        Form {
            paneIntro(
                "Diagnostics",
                "Server output is captured in the log. Optional tracing records prompts, cache decisions, output, and tool calls."
            )

            Section("Server log") {
                pathRow(
                    "Log folder",
                    field: .logDirectory,
                    help: "Where DS Menu Bar keeps the captured server output"
                )
                fileNameRow(
                    "Log file name",
                    field: .log,
                    help: "stdout and stderr captured by DS Menu Bar"
                )
                integerRow(
                    "Maximum size per log (MB)",
                    value: $draft.logMaxSizeMB,
                    errorKey: .logMaxSizeMB,
                    note: "One rotated backup is retained; total log storage may reach twice this size."
                )
                LabeledContent("Log files") {
                    HStack {
                        Button("Open Log in Console") {
                            ServerLogActions.openInConsole(logPath: server.logPath)
                        }
                        Button("Delete Logs", role: .destructive, action: deleteLogs)
                            .disabled(deleteLogsDisabled)
                    }
                }
            }

            Section("Request trace") {
                Toggle("Record request trace", isOn: $draft.traceEnabled)
                // Where the trace goes only means something while it is being
                // recorded, so those rows follow the toggle the way the disk
                // cache rows follow theirs. Deleting acts on a file that is
                // already on disk, so it stays: a trace holds prompt text, and
                // turning recording off must not be the thing that strands it.
                if draft.traceEnabled {
                    pathRow(
                        "Trace folder",
                        field: .traceDirectory,
                        help: "Where ds4-server writes the request trace"
                    )
                    fileNameRow(
                        "Trace file name",
                        field: .trace,
                        help: "The ds4-server request trace"
                    )
                }
                LabeledContent("Trace data") {
                    Button("Delete Trace", role: .destructive, action: deleteTrace)
                        .disabled(
                            deleteTraceDisabled ||
                            draft.tracePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            server.isWritingTrace(at: draft.tracePath)
                        )
                        .help(
                            server.isWritingTrace(at: draft.tracePath)
                                ? "Stop the server or apply tracing off before deleting the active trace."
                                : "Delete the request trace at \(DS4ServerCommand.presentingPath(draft.tracePath))"
                        )
                }
            }

            Section("Server diagnostics") {
                numericTextRow(
                    "Simulate used memory",
                    text: simulateUsedMemoryTextBinding,
                    errorKey: .simulateUsedMemory,
                    note: numericTextHelp(
                        for: .simulateUsedMemory,
                        prefix: "Optional GiB value, such as 8 or 40GB, for testing memory-pressure behavior."
                    )
                )
            }

        }
    }

    // MARK: Shared rows and helpers

    @ViewBuilder
    func paneIntro(_ title: String, _ description: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title2.weight(.semibold))
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    func textRow(
        _ title: String,
        text: Binding<String>,
        errorKey: ServerConfiguration.Config.Field? = nil,
        note: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("", text: text)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180, maxWidth: 260)
                    .accessibilityLabel(title)
            }
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let errorKey, let error = validationErrors[errorKey] {
                validationLabel(error, for: errorKey)
            }
        }
    }

    /// Informs without blocking Apply: the machine may still load the model.
    @ViewBuilder
    var residentMemoryWarningLabel: some View {
        if let warning = modelProfile.residentMemoryWarning(
            ssdStreamingEnabled: draft.ssdStreamingEnabled,
            qwenNGramsInRAM: draft.qwenNGramsInRAM,
            target: launchTarget
        ) {
            memoryWarningLabel(warning)
        }
    }

    func memoryWarningLabel(_ warning: String) -> some View {
        Label(warning, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.orange)
    }

    /// A number with an optional `GB` suffix, shown grouped like an integer
    /// row and committed the same way.
    func numericTextRow(
        _ title: String,
        text: Binding<String>,
        errorKey: ServerConfiguration.Config.Field? = nil,
        note: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("", value: text, format: DS4GroupedNumericTextStyle())
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 180, maxWidth: 260)
                    .accessibilityLabel(title)
            }
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let errorKey, let error = validationErrors[errorKey] {
                validationLabel(error, for: errorKey)
            }
        }
    }

    @ViewBuilder
    func integerRow(
        _ title: String,
        value: Binding<Int>,
        errorKey: ServerConfiguration.Config.Field,
        note: String? = nil,
        // Token counts read better grouped; identifiers like a port number do
        // not — "8,000" is not how anyone writes a port.
        grouped: Bool = true
    ) -> some View {
        let constraint = draft.integerConstraint(for: errorKey, modelProfile: modelProfile)
        let text = { (number: Int) in grouped ? number.groupedText : String(number) }
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("", value: value, format: DS4IntegerTextStyle(grouped: grouped))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
                    .accessibilityLabel(title)
            }
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let constraint {
                let range = constraint.minimum == constraint.maximum
                    ? "Required value: \(text(constraint.minimum))"
                    : "Valid range: \(text(constraint.minimum))–\(text(constraint.maximum))"
                let recommended = constraint.recommendedValue.map { "New-profile value: \(text($0))" }
                Text([range, constraint.sentinelDescription, recommended].compactMap { $0 }.joined(separator: ". "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = validationErrors[errorKey] {
                validationLabel(error, for: errorKey)
            }
        }
    }

    @ViewBuilder
    func decimalRow(
        _ title: String,
        value: Binding<Double>,
        errorKey: ServerConfiguration.Config.Field,
        note: String? = nil
    ) -> some View {
        let constraint = draft.decimalConstraint(for: errorKey)
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("", value: value, format: DS4DecimalTextStyle())
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
                    .accessibilityLabel(title)
            }
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let constraint {
                Text("Valid range: \(constraint.minimum.groupedText)–\(constraint.maximum.groupedText)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = validationErrors[errorKey] {
                validationLabel(error, for: errorKey)
            }
        }
    }

    /// Paths are chosen, never typed: a panel returns something that exists,
    /// which removes a whole class of unusable values before they reach the
    /// draft. The path is plain text rather than selectable text, which does
    /// not survive a truncating fixed-width frame in a form row; Copy Path and
    /// the tooltip carry the full value instead.
    @ViewBuilder
    func pathRow(
        _ title: String,
        field: SettingsPathField,
        errorKey: ServerConfiguration.Config.Field? = nil,
        help: String
    ) -> some View {
        let path = presentedPath(for: field)
        let directory = field.choosesDirectory
        VStack(alignment: .leading, spacing: 4) {
            // The path sits on its own line rather than in the value slot: a
            // row that has to divide its width between a label, a path, and a
            // button gives the path whatever is left, which for the first row
            // of a section is nothing at all. On its own line it gets the full
            // width, which these paths need anyway.
            LabeledContent(title) {
                HStack(spacing: 8) {
                    recentPathsMenu(title, field: field)
                    Button(directory ? "Choose Folder…" : "Choose…") {
                        choosePath(field: field)
                    }
                    .accessibilityLabel(
                        directory ? "Choose folder for \(title)" : "Choose file for \(title)"
                    )
                }
            }
            // A filled monospaced field, like the command preview in General:
            // plain text on the card reads as more label, and a path has to be
            // scannable as the row's value. The leading glyph separates a row
            // that picks a folder from one that picks a file.
            HStack(spacing: 6) {
                Image(systemName: directory ? "folder" : "doc")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                Text(path.isEmpty ? "None selected" : path)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(path.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .help(path)
                .accessibilityLabel("\(title) path")
                .accessibilityValue(path.isEmpty ? "None selected" : path)
                .contextMenu {
                    if !path.isEmpty {
                        Button("Copy Path") { copyPath(for: field) }
                    }
                }
            Text(help).font(.footnote).foregroundStyle(.secondary)
            if let errorKey, let error = validationErrors[errorKey] {
                validationLabel(error, for: errorKey)
            }
        }
    }

    /// The name half of a file the app creates. Paired with the folder row
    /// above it, which is a panel like every other path.
    @ViewBuilder
    func fileNameRow(
        _ title: String,
        field: SettingsFileNameField,
        help: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("", text: fileNameBinding(for: field))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 260, maxWidth: 420)
                    .accessibilityLabel(title)
            }
            Text(help).font(.footnote).foregroundStyle(.secondary)
            if let error = validationErrors[field.errorKey] {
                validationLabel(error, for: field.errorKey)
            }
        }
    }

    /// A validation message under the row it is about. Every message sits in
    /// its row's VStack, so the height it adds is its own plus that stack's
    /// spacing, and it reports that height so the window is fitted without
    /// it; see `fitted(_:)`.
    @ViewBuilder
    func validationLabel(
        _ message: String,
        for key: ServerConfiguration.Config.Field
    ) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { height in
                validationMessages.heights[key] = height + SettingsValidationMessages.rowSpacing
            }
            .onAppear { validationMessages.shown.insert(key) }
            .onDisappear { validationMessages.shown.remove(key) }
    }

    var powerBinding: Binding<Double> {
        Binding(
            get: { Double(draft.powerPercent) },
            set: { draft.powerPercent = Int($0.rounded()) }
        )
    }

    var visionHelp: String {
        if modelProfile.isFlashVisionExperimental {
            return "Matching DeepSeek V4 Flash Vision Experimental encoder GGUF; required when enabled"
        }
        switch modelProfile.family {
        case .glm53Flash: return "Optional GLM 5.3 Flash vision encoder GGUF; required when enabled"
        case .deepSeek41: return "Matching DeepSeek V4.1 Flash vision encoder GGUF; required when enabled"
        case .qwen38, .qwen435B: return "Qwen3-VL mmproj GGUF (clip / qwen3vl_merger); required when enabled"
        case .mistral5Nano, .mistral5Flash, .mistral5:
            return "Matching Mistral 5 vision encoder GGUF (mistral5-vision); required when enabled"
        default: return "Compatible vision GGUF; required when enabled"
        }
    }

    var ssdStreamingUnavailableReason: String {
        guard modelProfile.isQwen else { return "Unavailable for \(modelProfile.displayName)" }
        if modelProfile.isSplitQwenModel { return "Unavailable for split GGUF" }
        if modelProfile.hasBF16Experts && launchTarget.serverStreamsQwenExperts {
            return "Unavailable for BF16 experts with this ds4-server"
        }
        return "Unavailable with this ds4-server"
    }

    var qwenNGramsInRAMHelp: String {
        if let bytes = modelProfile.qwenNGramByteCount {
            let gib = (Double(bytes) / 1_073_741_824.0).formatted(
                FloatingPointFormatStyle<Double>.number
                    .precision(.fractionLength(2))
                    .locale(.settingsNumbers)
            )
            return "Passes --ngrams-in-ram to keep the \(gib) GiB BF16 n-gram table in unified memory instead of reading rows from SSD."
        }
        return "Passes --ngrams-in-ram to keep the BF16 n-gram table in unified memory instead of reading rows from SSD."
    }

    var ssdCacheHelp: String {
        numericTextHelp(
            for: .ssdStreamingCacheExperts,
            prefix: "A GiB budget such as 40GB is also accepted."
        )
    }

    func numericTextHelp(
        for field: ServerConfiguration.Config.Field,
        prefix: String
    ) -> String {
        guard let constraint = draft.numericTextConstraint(for: field, modelProfile: modelProfile) else {
            return prefix
        }
        return "\(prefix) \(constraint.rangeDescription). \(constraint.sentinelDescription)."
    }

    func fileNameBinding(for field: SettingsFileNameField) -> Binding<String> {
        Binding(
            get: { fileNameText(for: field) },
            set: { newValue in
                switch field {
                case .log: logNameText = newValue
                case .trace: traceNameText = newValue
                }
                fileNameDidChange(field)
            }
        )
    }

    func fileNameDidChange(_ field: SettingsFileNameField) {
        if isApplyingSettings {
            applyValidationID = nil
            isApplyingSettings = false
        }
        // Hold the draft at its last usable value while the text is not a
        // name, so Apply can never write a path built from a rejected one.
        if fileNameError(for: field) == nil {
            let name = fileNameText(for: field).trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case .log:
                draft.logPath = DS4ServerCommand.storingFilePath(
                    directory: DS4ServerCommand.fileDirectory(of: draft.logPath),
                    name: name
                )
            case .trace:
                draft.tracePath = DS4ServerCommand.storingFilePath(
                    directory: DS4ServerCommand.fileDirectory(of: draft.tracePath),
                    name: name
                )
            }
        }
        validationErrors = settingsValidationErrors(for: draft)
    }

    /// What a row shows for its selection: `~` for the home directory, and a
    /// GGUF inside ds4-server's folder relative to it.
    func presentedPath(for field: SettingsPathField) -> String {
        let directory = DS4ServerCommand.serverDirectory(for: draft.serverPath)
        switch field {
        case .server:
            return DS4ServerCommand.presentingPath(draft.serverPath)
        case .model:
            return DS4ServerCommand.presentingResourcePath(draft.modelPath, relativeTo: directory)
        case .mtp:
            return DS4ServerCommand.presentingResourcePath(draft.mtpPath, relativeTo: directory)
        case .vision:
            return DS4ServerCommand.presentingResourcePath(draft.visionPath, relativeTo: directory)
        case .kvDiskDirectory:
            return DS4ServerCommand.presentingPath(draft.kvDiskDir)
        case .logDirectory:
            return DS4ServerCommand.presentingPath(DS4ServerCommand.fileDirectory(of: draft.logPath))
        case .traceDirectory:
            return DS4ServerCommand.presentingPath(
                DS4ServerCommand.fileDirectory(of: draft.tracePath)
            )
        }
    }

    /// Recently applied paths for a row, when there is another one to switch
    /// to. Entries are shown the way the row shows its value — `~` for home
    /// and relative to the chosen ds4-server — so two downloads with the same
    /// name stay apart. A file gone from a mounted disk is not offered; one on
    /// an unmounted volume, or no longer usable, is listed disabled with the
    /// reason. While the model is being re-read the family, and so the list,
    /// is not settled yet, and the menu waits for it.
    @ViewBuilder
    func recentPathsMenu(_ title: String, field: SettingsPathField) -> some View {
        let alternatives = recentPathAlternatives(for: field)
        if let list = recentList(for: field), !alternatives.isEmpty {
            Menu {
                ForEach(alternatives, id: \.path) { entry in
                    Button {
                        applyPickedPath(field, path: entry.path)
                    } label: {
                        Text(recentPathTitle(entry, list: list))
                    }
                    .disabled(entry.availability != .available)
                }
                Divider()
                Button("Clear Menu") {
                    server.clearRecentSelections(field: list.field, scope: list.scope)
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(isRefreshingDerivedState)
            .help("Previously used paths")
            .accessibilityLabel("Previously used paths for \(title)")
        }
    }

    /// The history a row draws from, or nil when it has none: paths the app
    /// names itself, the KV directory, a vision or support row before the
    /// model's family is known, and the support row with MTP off. The support
    /// row's list follows the mode, because DSpark and legacy MTP files are
    /// not interchangeable.
    func recentList(for field: SettingsPathField) -> RecentSelections.List? {
        let scope = modelProfile.isKnown ? modelProfile.recentResourceScope : nil
        switch field {
        case .server:
            return RecentSelections.List(.server)
        case .model:
            return RecentSelections.List(.model)
        case .vision:
            return RecentSelections.List(.vision, scope: scope)
        case .mtp:
            switch draft.mtpMode {
            case .dspark: return RecentSelections.List(.dspark, scope: scope)
            case .external: return RecentSelections.List(.legacyMTP, scope: scope)
            case .off, .embedded: return nil
            }
        case .kvDiskDirectory, .logDirectory, .traceDirectory:
            return nil
        }
    }

    struct RecentPathEntry {
        let path: String
        let availability: ServerConfiguration.Config.RecentPathAvailability
    }

    /// Remembered paths for this row that name a different file from the one
    /// it holds now, one entry per file, leaving out files that are gone. Two
    /// spellings can still meet here after the history was written: relative
    /// entries resolve against the draft's ds4-server, which may since have
    /// changed, so the most recent spelling is the one shown.
    func recentPathAlternatives(for field: SettingsPathField) -> [RecentPathEntry] {
        guard let list = recentList(for: field) else { return [] }
        let fileKey = ServerConfiguration.Config.recentFileKey(
            field: list.field,
            serverPath: draft.serverPath
        )
        var seen: Set<String> = [fileKey(storedPath(for: field))]
        return server.recentSelections
            .recentPaths(for: list.field, scope: list.scope)
            .filter { seen.insert(fileKey($0)).inserted }
            .map { path in
                RecentPathEntry(
                    path: path,
                    availability: ServerConfiguration.Config.recentPathAvailability(
                        path,
                        field: list.field,
                        serverPath: draft.serverPath
                    )
                )
            }
            .filter { $0.availability != .missing }
    }

    func recentPathTitle(_ entry: RecentPathEntry, list: RecentSelections.List) -> String {
        let label: String
        switch list.field {
        case .server:
            label = DS4ServerCommand.presentingPath(entry.path)
        case .model, .vision, .dspark, .legacyMTP:
            label = DS4ServerCommand.presentingResourcePath(
                entry.path,
                relativeTo: DS4ServerCommand.serverDirectory(for: draft.serverPath)
            )
        }
        switch entry.availability {
        case .available, .missing:
            return label
        case .volumeNotMounted:
            return "\(label) — Volume not mounted"
        case .unusable:
            return "\(label) — \(list.field == .server ? "Not executable" : "Not readable")"
        }
    }

    @ViewBuilder
    func supportModelStatus(expected: DS4SupportKind) -> some View {
        if !draft.mtpPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            LabeledContent("Detected support type") {
                Text(supportProfile.kind.title)
                    .foregroundStyle(supportProfile.kind == expected ? Color.secondary : Color.red)
            }
            if supportProfile.isUsable {
                LabeledContent("Checkpoint") {
                    Text(supportProfile.checkpointName ?? "Unrecognized")
                        .foregroundStyle(supportProfile.isCompatible(with: modelProfile) ? Color.secondary : Color.red)
                }
            }
        }
    }
}
