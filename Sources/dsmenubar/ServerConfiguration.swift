// SPDX-FileCopyrightText: Copyright James Martin and DS Menu Bar contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import os.log
import ServiceManagement

// MARK: - ServerConfiguration

/// Owns the user-editable configuration and its persistence.
///
/// The configuration intentionally models only the supported local Metal
/// server workflow. Distributed, CUDA, and other multi-node options remain
/// command-line concerns.
final class ServerConfiguration {
    private var values = Config()
    private let defaults: UserDefaults
    private(set) var showsPerformanceInMenuBar: Bool
    private(set) var keepsAwakeWhileRunning: Bool
    private(set) var confirmQuitWhileServerActive: Bool
    private(set) var autoRestartServer: Bool
    private(set) var recentSelections: RecentSelections
    private let log = OSLog(subsystem: "com.jiiim.ds-menu-bar", category: "config")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showsPerformanceInMenuBar = defaults.bool(forKey: Self.performanceDisplayKey)
        keepsAwakeWhileRunning = defaults.bool(forKey: Self.keepAwakeKey)
        // Default-on, read rather than registered: `register(defaults:)` writes
        // a process-wide registration domain, so it would change the missing-key
        // answer for every other UserDefaults instance, suites included.
        // Deleting the key still restores the default.
        if defaults.object(forKey: Self.confirmQuitKey) == nil {
            confirmQuitWhileServerActive = true
        } else {
            confirmQuitWhileServerActive = defaults.bool(forKey: Self.confirmQuitKey)
        }
        if defaults.object(forKey: Self.autoRestartKey) == nil {
            autoRestartServer = true
        } else {
            autoRestartServer = defaults.bool(forKey: Self.autoRestartKey)
        }
        if let data = defaults.data(forKey: Self.recentSelectionsKey),
           let recents = try? JSONDecoder().decode(RecentSelections.self, from: data) {
            recentSelections = recents
        } else {
            recentSelections = RecentSelections()
        }
        loadConfig()
    }

    // MARK: Codable snapshot

    /// One persisted Codable value keeps migration and testing straightforward.
    struct Config: Codable, Equatable {
        // Model and server identity.
        var serverPath = ""
        var modelPath = "ds4flash.gguf"
        var host = "127.0.0.1"
        var port = 8000

        // Runtime and local Metal performance.
        /// Zero means use ds4-server's default.
        var defaultTokens = 0
        var ctxSize = 1_000_000
        /// Zero means use the engine's automatic helper-thread behavior.
        var threads = 0
        var powerPercent = 100
        /// Zero means use the model/backend default.
        var prefillChunk = 0
        var warmWeights = false
        var quality = false

        // HTTP server.
        var corsEnabled = false
        /// Zero disables native session batching. Values greater than zero are
        /// passed as --batched-session.
        var batchedSessions = 0
        var mixedPrefillQuantum = 128

        // Optional SSD-backed model streaming.
        var ssdStreamingEnabled = false
        var ssdStreamingCold = false
        /// Empty means automatic. Otherwise this is a positive expert count or
        /// a positive GiB budget such as "40GB", matching ds4's parser.
        var ssdStreamingCacheExperts = ""
        /// -1 means automatic; zero explicitly disables full-layer residency.
        var ssdStreamingFullLayers = -1
        /// Zero means automatic; otherwise this must be positive.
        var ssdStreamingPreloadExperts = 0

        // Disk KV cache. Off by default: it writes checkpoints under kvDiskDir
        // and only pays off for repeated prefixes, so it is opt-in.
        var kvDiskEnabled = false
        var kvDiskDir = "/tmp/ds4-kv"
        var kvDiskSpaceMB = 131_072
        var kvCacheMinTokens = 512
        var kvCacheColdMaxTokens = 30_000
        // Preserve DS Menu Bar's existing default rather than silently changing
        // the behavior of existing installations.
        var kvCacheContinuedIntervalTokens = 25_000
        var kvCacheBoundaryTrimTokens = 32
        var kvCacheBoundaryAlignTokens = 2_048
        var kvCacheRejectDifferentQuant = false
        var disableExactDSMLToolReplay = false
        var toolMemoryMaxIDs = 100_000

        // Model-specific tuning. The values are the effective profile for
        // modelPath; modelProfiles remembers separate values for other models.
        var mtpPath = DS4TuningProfile.flashDSparkDefaultPath
        var qwenMTPDepth = QwenMTPDepth.automatic
        var qwenYarnFactor = QwenYarnFactor.off
        var qwenImageMaxTokens = 1_024
        var qwenNGramsInRAM = false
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

        var automaticDSparkConfidence: Double {
            mtpExactSampling ? 0.8 : 0.6
        }

        /// Profiles are keyed by the canonical selected-model path. The map is
        /// persisted with the configuration so switching models restores the
        /// user's previous tuning choices instead of sharing one global set.
        var modelProfiles: [String: DS4TuningProfile] = [:]

        /// Compatibility surface for callers and old tests. New code should
        /// use mtpMode because embedded GLM MTP has no support-model path.
        var mtpEnabled: Bool {
            get { mtpMode != .off }
            set { mtpMode = newValue ? .external : .off }
        }

        // Diagnostics and application behavior.
        var traceEnabled = false
        var tracePath = "~/Library/Logs/dsmenubar/ds4-trace.log"
        var logPath = "~/Library/Logs/dsmenubar/ds4.log"
        var logMaxSizeMB = 10
        var launchAtLogin = false
    }

    // MARK: Configuration access

    /// The only property read individually outside a snapshot: the menu-bar
    /// "Open Log in Console" action and the failure-reason tail both need it
    /// without taking a full copy of the configuration.
    var logPath: String { values.logPath }

    /// Return an immutable value snapshot suitable for a Settings draft or a
    /// process launch. A value snapshot prevents half-edited settings from
    /// reaching a child process.
    func snapshot() -> Config {
        values
    }

    /// Replace the active configuration with a validated Settings snapshot.
    func replace(with config: Config) {
        values = config.normalized().storingCurrentModelProfile()
    }

    // MARK: Persistence

    private static let configKey = "dsmenubar.config"
    private static let performanceDisplayKey = "dsmenubar.showPerformanceInMenuBar"
    private static let keepAwakeKey = "dsmenubar.keepAwakeWhileServerRuns"
    private static let confirmQuitKey = "dsmenubar.confirmQuitWhileServerActive"
    private static let autoRestartKey = "dsmenubar.autoRestartServer"
    private static let recentSelectionsKey = "dsmenubar.recentSelections"

    var needsInitialSetup: Bool {
        guard defaults.object(forKey: Self.configKey) != nil else { return true }
        return values.serverPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            values.modelPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func loadConfig() {
        if let data = defaults.data(forKey: Self.configKey),
           let config = try? JSONDecoder().decode(Config.self, from: data) {
            values = config.normalized()
                .resolvingModelProfileKeys()
                .storingCurrentModelProfile()
            seedRecentSelectionsFromConfiguration()
        }
    }

    func completeInitialSetup(
        serverPath: String,
        modelPath: String,
        modelProfile: DS4ModelProfile? = nil
    ) {
        var configured = values
        configured.serverPath = serverPath
        configured.modelPath = modelPath
        configured = configured.normalized()
        let profile = modelProfile ?? GGUFModelInspector.profile(for: configured.modelPath)
        configured = configured.restoringTuningDefaults(for: profile)
        configured = configured.storingCurrentModelProfile()
        values = configured
        persistConfig()
        // The files chosen at setup are the first entries in the recent menus,
        // so the pickers have something to offer before the user returns to
        // them from Settings.
        updateRecentSelections { recents in
            recents.record(
                configured.serverPath,
                for: .server,
                fileKey: Config.recentFileKey(field: .server, serverPath: configured.serverPath)
            )
            recents.record(
                configured.modelPath,
                for: .model,
                fileKey: Config.recentFileKey(field: .model, serverPath: configured.serverPath)
            )
        }
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: Self.configKey)
        }
    }

    /// Why a launch-at-login request did not take full effect. Returned by
    /// `save()` so Settings can say so: the read-back below can flip the toggle
    /// back off, and a toggle that silently undoes itself reads as a bug.
    enum LoginItemWarning {
        case enableFailed(String)
        case disableFailed(String)
        case approvalRequired

        var message: String {
            switch self {
            case .enableFailed(let reason):
                return "Launch at login could not be enabled — \(reason)"
            case .disableFailed(let reason):
                return "Launch at login could not be disabled — \(reason)"
            case .approvalRequired:
                return "Launch at login needs approval in System Settings › General › Login Items."
            }
        }
    }

    struct LoginItemUpdate {
        let isEnabled: Bool
        let warning: String?
    }

    /// Apply this app-only setting immediately without sending the server
    /// configuration through its staged Apply & Restart path.
    func setLaunchAtLogin(_ requested: Bool) -> LoginItemUpdate {
        values.launchAtLogin = requested
        let warning = applyLoginItem()?.message
        persistConfig()
        return LoginItemUpdate(isEnabled: values.launchAtLogin, warning: warning)
    }

    /// Persist this app-only display preference immediately. It does not alter
    /// ds4-server's command line and must not enter the Apply & Restart path.
    func setShowsPerformanceInMenuBar(_ requested: Bool) {
        showsPerformanceInMenuBar = requested
        defaults.set(requested, forKey: Self.performanceDisplayKey)
    }

    /// Persist the keep-awake preference immediately, on the same terms: it is
    /// an app behavior, not part of ds4-server's command line.
    func setKeepsAwakeWhileRunning(_ requested: Bool) {
        keepsAwakeWhileRunning = requested
        defaults.set(requested, forKey: Self.keepAwakeKey)
    }

    /// Persist the quit-confirmation preference immediately. Like the two
    /// preferences above, it is an app behavior and must not enter the Apply &
    /// Restart path — and `Restore All Tuning Defaults` must not reset it.
    func setConfirmQuitWhileServerActive(_ requested: Bool) {
        confirmQuitWhileServerActive = requested
        defaults.set(requested, forKey: Self.confirmQuitKey)
    }

    /// Persist the auto-restart preference immediately, on the same terms: it
    /// is an app behavior, not part of ds4-server's command line.
    func setAutoRestartServer(_ requested: Bool) {
        autoRestartServer = requested
        defaults.set(requested, forKey: Self.autoRestartKey)
    }

    /// Remember the paths an Apply changed, for the rows' recent menus. Like
    /// the preferences above this is app-only state: it never enters the
    /// applied configuration or the launch command, and nothing is
    /// remembered until a configuration is applied. `previousModel` is the
    /// profile of the model `previous` ran, when it is known; the vision and
    /// support paths it used are filed under that family.
    ///
    /// Entries whose file is gone from a mounted volume are dropped at the
    /// same time, so a history the user has stopped curating does not keep
    /// them. One on an unmounted volume stays.
    func recordAppliedSelections(
        previous: Config,
        previousModel: DS4ModelProfile?,
        previousTarget: DS4LaunchTarget? = nil,
        appliedModel: DS4ModelProfile,
        appliedTarget: DS4LaunchTarget? = nil
    ) {
        let applied = values
        updateRecentSelections { recents in
            recents.recordApply(
                from: RecentSelections.entries(
                    in: previous, model: previousModel, target: previousTarget
                ),
                to: RecentSelections.entries(
                    in: applied, model: appliedModel, target: appliedTarget
                ),
                fileKey: { Config.recentFileKey(field: $0.field, serverPath: applied.serverPath) }
            )
            recents.prune { list, path in
                Config.recentPathAvailability(
                    path,
                    field: list.field,
                    serverPath: applied.serverPath
                ) == .missing
            }
        }
    }

    /// Forget one row's history. This takes effect at once, like Clear Menu
    /// in a document app's Open Recent: it changes no setting, so there is
    /// nothing for Apply to confirm.
    func clearRecentSelections(field: RecentSelections.Field, scope: String? = nil) {
        updateRecentSelections { $0.clear(field, scope: scope) }
    }

    private func seedRecentSelectionsFromConfiguration() {
        let current = values
        updateRecentSelections { recents in
            recents.seed(
                current.serverPath,
                for: .server,
                fileKey: Config.recentFileKey(field: .server, serverPath: current.serverPath)
            )
            recents.seed(
                current.modelPath,
                for: .model,
                fileKey: Config.recentFileKey(field: .model, serverPath: current.serverPath)
            )
        }
    }

    /// Persist the history only when a change actually altered it.
    private func updateRecentSelections(_ change: (inout RecentSelections) -> Void) {
        var recents = recentSelections
        change(&recents)
        guard recents != recentSelections else { return }
        recentSelections = recents
        if let data = try? JSONEncoder().encode(recentSelections) {
            defaults.set(data, forKey: Self.recentSelectionsKey)
        }
    }

    /// Persist the current configuration and apply launch-at-login. Login-item
    /// state is read back because unsigned/debug builds can reject registration.
    @discardableResult
    func save() -> LoginItemWarning? {
        let warning = applyLoginItem()
        persistConfig()
        return warning
    }

    /// Whether the app is currently registered as a login item — including the
    /// registered-but-awaiting-approval state, since re-registering does not
    /// advance it.
    private static var isLoginItemActive: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    /// Register or unregister only when the live login-item state differs from
    /// the requested one. The calls are idempotent, but every Apply persists the
    /// whole configuration, and an Apply that never touched the toggle has no
    /// reason to make an SMAppService call at all.
    private func applyLoginItem() -> LoginItemWarning? {
        let requested = values.launchAtLogin
        var failure: String?
        if requested != Self.isLoginItemActive {
            do {
                if requested {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                failure = error.localizedDescription
                os_log(.error, log: log, "login item %{public}s failed: %{public}@",
                       requested ? "enable" : "disable", error.localizedDescription)
            }
        }

        let status = SMAppService.mainApp.status
        values.launchAtLogin = (status == .enabled || status == .requiresApproval)

        // Report only on an end state that differs from what was asked for; a
        // call that threw but landed in the requested state needs no message.
        if values.launchAtLogin != requested {
            let reason = failure ?? "the system reports it as \(Self.describe(status))"
            return requested ? .enableFailed(reason) : .disableFailed(reason)
        }
        if requested && status == .requiresApproval { return .approvalRequired }
        return nil
    }

    private static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: return "not registered"
        case .enabled: return "enabled"
        case .requiresApproval: return "awaiting approval"
        case .notFound: return "not found"
        @unknown default: return "in an unknown state"
        }
    }
}

// MARK: - Server limits and validation

enum DS4ConfigurationLimits {
    static let maxParserInteger = Int(Int32.max)
    static let maxParserUnsignedInteger = UInt64(UInt32.max)
    static let maxGiB = UInt64.max / (1_024 * 1_024 * 1_024)
    /// Ports below 1024 are privileged: binding one needs root, and the app
    /// launches ds4-server as a plain child of itself, so the whole range is
    /// unreachable. Offering it in Settings only buys an EACCES in the server
    /// log, well after the user has left the field that caused it.
    static let minPort = 1_024
    static let maxPort = 65_535
    static let minPowerPercent = 1
    static let maxPowerPercent = 100
    static let minMTPDraft = 1
    static let maxMTPDraft = 16
    static let minMTPMargin = 0.0
    static let maxMTPMargin = 1_000.0
    static let minQwenImageTokens = 64
    static let maxQwenImageTokens = 16_383
}

struct DS4IntegerConstraint: Equatable {
    let minimum: Int
    let maximum: Int
    let sentinelDescription: String?
    let defaultValue: Int?
    let recommendedValue: Int?
    let step: Int
    let units: String?
    let source: String

    init(
        minimum: Int,
        maximum: Int,
        sentinelDescription: String?,
        defaultValue: Int? = nil,
        recommendedValue: Int? = nil,
        step: Int = 1,
        units: String? = nil,
        source: String = "ds4-server option parser"
    ) {
        self.minimum = minimum
        self.maximum = maximum
        self.sentinelDescription = sentinelDescription
        self.defaultValue = defaultValue
        self.recommendedValue = recommendedValue
        self.step = step
        self.units = units
        self.source = source
    }

    func contains(_ value: Int) -> Bool { (minimum...maximum).contains(value) }
}

struct DS4DecimalConstraint: Equatable {
    let minimum: Double
    let maximum: Double
    let defaultValue: Double?
    let recommendedValue: Double?
    let step: Double
    let source: String

    func contains(_ value: Double) -> Bool {
        value.isFinite && (minimum...maximum).contains(value)
    }
}

/// The app's text is English, so numbers read one way on every Mac: commas
/// and ASCII digits, whatever the region. Limits in hints and errors, the
/// fields they describe, and the strings written into the app all agree.
extension Locale {
    static let settingsNumbers = Locale(identifier: "en_US")
}

extension BinaryInteger {
    var groupedText: String {
        formatted(IntegerFormatStyle<Self>(locale: .settingsNumbers))
    }
}

extension Double {
    var groupedText: String {
        formatted(FloatingPointFormatStyle<Double>.number.locale(.settingsNumbers))
    }
}

/// Shows a numeric text setting with digit grouping while the configuration
/// keeps what ds4 receives, as `DS4IntegerTextStyle` does for the integer
/// settings. Text that does not begin with a number is left for validation
/// to report.
struct DS4GroupedNumericTextStyle: ParseableFormatStyle {
    struct Strategy: ParseStrategy {
        func parse(_ value: String) -> String {
            DS4NumericTextConstraint.commandLineText(value)
        }
    }

    var parseStrategy: Strategy { Strategy() }

    func format(_ value: String) -> String {
        let text = DS4NumericTextConstraint.commandLineText(value)
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        guard let number = UInt64(digits) else { return value }
        return number.groupedText + text.dropFirst(digits.count)
    }
}

/// An integer setting, grouped unless it is an identifier such as a port. Text
/// that is not a whole number is refused: `.number` stops at the first
/// character it cannot read, turning 8.192 into 8.
struct DS4IntegerTextStyle: ParseableFormatStyle {
    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> Int {
            guard let number = Int(DS4NumericTextConstraint.commandLineText(value)) else {
                throw CocoaError(.formatting)
            }
            return number
        }
    }

    var grouped = true
    var parseStrategy: Strategy { Strategy() }

    func format(_ value: Int) -> String {
        grouped ? value.groupedText : String(value)
    }
}

/// A decimal setting. A comma counts only where it groups thousands: the
/// standard parser reads 0,5 as 0 and 3,25 as 325, and in a decimal a comma
/// may well be meant as the point, so anything else is refused.
struct DS4DecimalTextStyle: ParseableFormatStyle {
    struct Strategy: ParseStrategy {
        private static let number = #"^-?([0-9]{1,3}(,[0-9]{3})+|[0-9]*)(\.[0-9]*)?$"#

        func parse(_ value: String) throws -> Double {
            let text = DS4NumericTextConstraint.asciiDigits(value)
            guard text.range(of: Self.number, options: .regularExpression) != nil,
                  let number = Double(text.replacingOccurrences(of: ",", with: "")) else {
                throw CocoaError(.formatting)
            }
            return number
        }
    }

    var parseStrategy: Strategy { Strategy() }

    func format(_ value: Double) -> String {
        value.formatted(
            FloatingPointFormatStyle<Double>.number
                .precision(.fractionLength(0...3))
                .locale(.settingsNumbers)
        )
    }
}

struct DS4NumericTextConstraint: Equatable {
    /// `value` trimmed, with digits from any script as ASCII.
    static func asciiDigits(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in value.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            if scalar.properties.generalCategory == .decimalNumber,
               let digit = scalar.properties.numericValue {
                scalars.append(Unicode.Scalar(UInt8(48 + Int(digit))))
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// The text ds4 receives, whose parsers take ASCII digits only. Limits
    /// are shown with commas, so a value typed the same way is accepted, as
    /// are digits from another script. A budget's suffix is always `GB`.
    static func commandLineText(_ value: String) -> String {
        var text = asciiDigits(value).replacingOccurrences(of: ",", with: "")
        if text.lowercased().hasSuffix("gb") {
            text = text.dropLast(2) + "GB"
        }
        return text
    }

    enum Syntax: Equatable {
        case gib
        case expertCountOrGiB
        case unsignedInteger
    }

    let syntax: Syntax
    let countMaximum: UInt64?
    let gibMaximum: UInt64
    let sentinelDescription: String
    let source: String

    func contains(_ value: String) -> Bool {
        let trimmed = Self.commandLineText(value)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        let hasGiBSuffix = lower.hasSuffix("gb")
        let digits = hasGiBSuffix ? String(lower.dropLast(2)) : lower
        guard !digits.isEmpty,
              digits.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }),
              let number = UInt64(digits) else { return false }

        if syntax == .unsignedInteger {
            return !hasGiBSuffix && number <= (countMaximum ?? UInt64.max)
        }
        guard number > 0 else { return false }

        if syntax == .expertCountOrGiB && !hasGiBSuffix {
            return number <= (countMaximum ?? DS4ConfigurationLimits.maxParserUnsignedInteger)
        }
        return number <= gibMaximum
    }

    var rangeDescription: String {
        switch syntax {
        case .gib:
            return "Valid range: 1–\(gibMaximum.groupedText) GiB"
        case .expertCountOrGiB:
            let count = countMaximum ?? DS4ConfigurationLimits.maxParserUnsignedInteger
            return "Valid range: 1–\(count.groupedText) experts, or 1–\(gibMaximum.groupedText)GB"
        case .unsignedInteger:
            return "Valid range: 0–\((countMaximum ?? UInt64.max).groupedText)"
        }
    }

    /// `rangeDescription` for the middle of a sentence; units keep their case.
    var rangeDescriptionInSentence: String {
        rangeDescription.prefix(1).lowercased() + rangeDescription.dropFirst()
    }
}

extension ServerConfiguration.Config {
    /// Identifies the field an error belongs to, so Settings can place a message
    /// next to the control that produced it. A typed enum rather than bare
    /// strings: a mismatch between the validator's key and the row's key would
    /// otherwise just silently hide the error.
    enum Field: String, CaseIterable {
        case serverPath, modelPath, host, port
        case defaultTokens, ctxSize, threads, powerPercent, prefillChunk
        case qwenNGramsInRAM
        case ssdStreamingEnabled
        case kvDiskDir, kvDiskSpaceMB, kvCacheMinTokens, kvCacheColdMaxTokens
        case kvCacheContinuedIntervalTokens, kvCacheBoundaryTrimTokens
        case kvCacheBoundaryAlignTokens, toolMemoryMaxIDs
        case batchedSessions, mixedPrefillQuantum
        case mtpMode, mtpPath, mtpDraft, mtpMargin, visionPath, dsparkConfidence
        case qwenImageMaxTokens
        case simulateUsedMemory
        case tracePath, logPath, logMaxSizeMB
        case ssdStreamingCacheExperts, ssdStreamingFullLayers, ssdStreamingPreloadExperts
    }

    func integerConstraint(
        for field: Field,
        modelProfile: DS4ModelProfile = .unknown
    ) -> DS4IntegerConstraint? {
        let parserMax = DS4ConfigurationLimits.maxParserInteger
        switch field {
        case .port:
            return .init(minimum: DS4ConfigurationLimits.minPort,
                         maximum: DS4ConfigurationLimits.maxPort,
                         sentinelDescription: nil, defaultValue: 8_000)
        case .defaultTokens:
            return .init(minimum: 0, maximum: parserMax, sentinelDescription: "0 = Server default", defaultValue: 0)
        case .threads:
            return .init(minimum: 0, maximum: parserMax, sentinelDescription: "0 = Automatic", defaultValue: 0)
        case .batchedSessions:
            return .init(minimum: 0, maximum: parserMax, sentinelDescription: "0 = Off", defaultValue: 0)
        case .ctxSize:
            let nativeMaximum = max(1, min(modelProfile.contextLength ?? parserMax, parserMax))
            let multiplier = modelProfile.isQwen ? qwenYarnFactor.multiplier : 1
            let maximum = nativeMaximum > parserMax / multiplier
                ? parserMax
                : nativeMaximum * multiplier
            let modelDefault = DS4TuningProfile.defaults(for: modelProfile).ctxSize
            let recommended = min(modelDefault, maximum)
            return .init(minimum: 1, maximum: maximum,
                         sentinelDescription: nil, recommendedValue: recommended, units: "tokens",
                         source: modelProfile.isQwen && qwenYarnFactor != .off
                            ? "selected GGUF context_length × Qwen YaRN factor and ds4-server parser"
                            : "selected GGUF context_length and ds4-server parser")
        case .powerPercent:
            let minimum = modelProfile.requiresFullPower
                ? DS4ConfigurationLimits.maxPowerPercent
                : DS4ConfigurationLimits.minPowerPercent
            return .init(minimum: minimum, maximum: DS4ConfigurationLimits.maxPowerPercent, sentinelDescription: nil,
                         defaultValue: 100, recommendedValue: 100, units: "%",
                         source: "selected model Metal backend and ds4-server --power parser")
        case .prefillChunk:
            guard modelProfile.supportsManualPrefill else { return nil }
            let familyMaximum: Int
            let source: String
            if modelProfile.isQwen {
                familyMaximum = 65_536
                source = "Qwen Metal prefill graph and selected context"
            } else if modelProfile.isMistral5 {
                familyMaximum = 6_553
                source = "Mistral 5 Metal prefill graph and selected context"
            } else {
                familyMaximum = parserMax
                source = "ds4-server parser and selected context"
            }
            let maximum = max(1, min(ctxSize, familyMaximum))
            let familyDefault = DS4TuningProfile.defaults(for: modelProfile.family).prefillChunk
            let recommended = min(familyDefault, maximum)
            return .init(
                minimum: 0,
                maximum: maximum,
                sentinelDescription: "0 = Automatic",
                recommendedValue: recommended,
                units: "tokens",
                source: source
            )
        case .mixedPrefillQuantum:
            let glm53 = modelProfile.family == .glm53Full || modelProfile.family == .glm53Flash ||
                modelProfile.family == .glm5Full
            return .init(minimum: glm53 ? 1_024 : 1, maximum: parserMax,
                         sentinelDescription: nil, defaultValue: glm53 ? 1_024 : 128,
                         units: "tokens", source: "ds4-server mixed-prefill scheduler")
        case .ssdStreamingFullLayers:
            guard modelProfile.isFullGLM else { return nil }
            return .init(
                minimum: -1,
                maximum: modelProfile.eligibleStreamingLayerCount ?? parserMax,
                sentinelDescription: "-1 = Automatic; 0 = Disabled",
                defaultValue: -1,
                source: "selected GGUF routed-layer metadata"
            )
        case .ssdStreamingPreloadExperts:
            return .init(
                minimum: 0,
                maximum: modelProfile.cacheableExpertCount ?? parserMax,
                sentinelDescription: "0 = Automatic",
                defaultValue: 0,
                source: "selected GGUF routed-layer and expert metadata"
            )
        case .kvDiskSpaceMB, .kvCacheMinTokens, .toolMemoryMaxIDs:
            return .init(minimum: 1, maximum: parserMax, sentinelDescription: nil)
        case .logMaxSizeMB:
            return .init(
                minimum: 1,
                maximum: 10_240,
                sentinelDescription: nil,
                defaultValue: 10,
                units: "MB",
                source: "DS Menu Bar log rotation"
            )
        case .kvCacheColdMaxTokens, .kvCacheContinuedIntervalTokens,
             .kvCacheBoundaryTrimTokens, .kvCacheBoundaryAlignTokens:
            return .init(minimum: 0, maximum: parserMax, sentinelDescription: "0 = Disabled")
        case .mtpDraft:
            guard modelProfile.supportsExternalMTP else { return nil }
            return .init(minimum: DS4ConfigurationLimits.minMTPDraft,
                         maximum: DS4ConfigurationLimits.maxMTPDraft,
                         sentinelDescription: nil,
                         defaultValue: 1,
                         recommendedValue: 1,
                         units: "tokens",
                         source: "ds4-server legacy autoregressive MTP")
        case .qwenImageMaxTokens:
            guard modelProfile.isQwen else { return nil }
            return .init(
                minimum: DS4ConfigurationLimits.minQwenImageTokens,
                maximum: DS4ConfigurationLimits.maxQwenImageTokens,
                sentinelDescription: nil,
                defaultValue: 1_024,
                recommendedValue: 1_024,
                units: "tokens",
                source: "DS4_QWEN4_IMAGE_MAX_TOKENS parser"
            )
        default:
            return nil
        }
    }

    func decimalConstraint(for field: Field) -> DS4DecimalConstraint? {
        switch field {
        case .mtpMargin:
            return .init(minimum: DS4ConfigurationLimits.minMTPMargin,
                         maximum: DS4ConfigurationLimits.maxMTPMargin,
                         defaultValue: 3, recommendedValue: 3, step: 0.1,
                         source: "ds4-server --mtp-margin parser")
        case .dsparkConfidence:
            return .init(minimum: 0, maximum: 1, defaultValue: nil,
                         recommendedValue: automaticDSparkConfidence, step: 0.01,
                         source: "ds4-server --dspark-confidence parser")
        default:
            return nil
        }
    }

    func numericTextConstraint(
        for field: Field,
        modelProfile: DS4ModelProfile = .unknown
    ) -> DS4NumericTextConstraint? {
        switch field {
        case .ssdStreamingCacheExperts:
            let maximum = modelProfile.cacheableExpertCount.map(UInt64.init)
                ?? DS4ConfigurationLimits.maxParserUnsignedInteger
            return .init(syntax: .expertCountOrGiB,
                         countMaximum: min(maximum, DS4ConfigurationLimits.maxParserUnsignedInteger),
                         gibMaximum: DS4ConfigurationLimits.maxGiB,
                         sentinelDescription: "Blank = Automatic",
                         source: "ds4 SSD parser and selected GGUF expert metadata")
        case .simulateUsedMemory:
            return .init(syntax: .gib, countMaximum: nil,
                         gibMaximum: DS4ConfigurationLimits.maxGiB,
                         sentinelDescription: "Blank = Off",
                         source: "ds4 GiB parser")
        default:
            return nil
        }
    }

    /// True when the selected model decodes batched sessions and MTP together.
    /// ds4-server takes this path only for Qwen embedded MTP on Metal; see
    /// `qwen4_batch_mtp` in ds4_server.c.
    func usesBatchedEmbeddedMTP(modelProfile: DS4ModelProfile) -> Bool {
        batchedSessions > 0 && mtpMode == .embedded &&
            modelProfile.supportsBatchedEmbeddedMTP
    }

    /// True when batching and MTP are both requested but the model cannot run
    /// them together. ds4-server does not refuse this combination — it starts
    /// and silently drops MTP — so the conflict is surfaced here instead.
    ///
    /// The Settings panes render their own wording for this, so the rule lives
    /// here rather than in the view: one model gaining batched MTP upstream
    /// must not need matching edits in three places.
    func hasBatchedSessionMTPConflict(modelProfile: DS4ModelProfile) -> Bool {
        batchedSessions > 0 && mtpMode != .off && modelProfile.isKnown &&
            !usesBatchedEmbeddedMTP(modelProfile: modelProfile)
    }

    /// The widest decode batch ds4-server speculates over in one pass, counted
    /// in sessions ready to decode in that cycle rather than resident slots;
    /// see `ds4_sessions_eval_batch_speculative_argmax`. A wider cycle keeps
    /// MTP and takes the sequential fallback: one speculative cycle per
    /// session. More resident slots than this are fine — only the sessions
    /// decoding at the same moment count against it.
    static let maxBatchedEmbeddedMTPDecodeWidth = 16

    /// Validate the constraints enforced by ds4-server's option parser plus
    /// cross-option constraints that would otherwise produce a misleading run.
    /// `launchTarget` describes the selected ds4-server; it decides whether
    /// Qwen can stream from SSD or preload BF16 n-grams into RAM.
    func validationErrors(
        modelProfile: DS4ModelProfile = .unknown,
        supportProfile: DS4SupportProfile = .unavailable,
        visionPathIsValid: Bool? = nil,
        visionProfile: DS4VisionProfile? = nil,
        launchTarget: DS4LaunchTarget = .unknown
    ) -> [Field: String] {
        var errors: [Field: String] = [:]
        func nonEmpty(_ value: String, field: Field, message: String) {
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors[field] = message
            }
        }
        func bounded(_ value: Int, field: Field, label: String) {
            guard let constraint = integerConstraint(for: field, modelProfile: modelProfile),
                  !constraint.contains(value) else { return }
            // Numbers are grouped everywhere but a port, which is an identifier.
            let text = { (number: Int) in field == .port ? String(number) : number.groupedText }
            if constraint.minimum == constraint.maximum {
                errors[field] = "\(label) must be \(text(constraint.minimum))"
            } else {
                errors[field] = "\(label) must be between \(text(constraint.minimum)) and \(text(constraint.maximum))"
            }
        }

        nonEmpty(serverPath, field: .serverPath, message: "Choose a ds4-server executable")
        nonEmpty(modelPath, field: .modelPath, message: "Choose a model file")
        if modelProfile.isSupportArtifact {
            errors[.modelPath] = "This is a \(modelProfile.displayName), not a main model. Choose a main model GGUF instead."
        } else if let splitError = modelProfile.splitModelError {
            errors[.modelPath] = splitError
        }
        if modelProfile.family == .qwen435B,
           launchTarget.serverSupportsQwen435B == false,
           errors[.serverPath] == nil {
            errors[.serverPath] = "This ds4-server does not support \(modelProfile.displayName); update ds4-server or choose another model"
        }
        if modelProfile.isMistral5,
           launchTarget.serverSupportsMistral5 == false,
           errors[.serverPath] == nil {
            errors[.serverPath] = "This ds4-server does not support \(modelProfile.displayName); update ds4-server or choose another model"
        }
        if modelProfile.usesTrellisExperts,
           launchTarget.serverSupportsTrellis == false,
           errors[.serverPath] == nil {
            errors[.serverPath] = "This ds4-server does not support TQ2 \(modelProfile.displayName) models; update ds4-server or choose another model"
        }
        nonEmpty(host, field: .host, message: "Host cannot be empty")
        // No hostname or address literal contains whitespace, so a space is
        // always a typo — and an expensive one. ds4-server's bind fails on it,
        // and the app builds its health-check URL from the same string, which
        // URLComponents rejects. Naming the field beats spending a launch to
        // report a URL error about a value the user can see is wrong.
        if errors[.host] == nil,
           host.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            errors[.host] = "Host cannot contain whitespace"
        }
        nonEmpty(logPath, field: .logPath, message: "Choose a server log file")
        bounded(logMaxSizeMB, field: .logMaxSizeMB, label: "Maximum size per log")

        bounded(port, field: .port, label: "Port")
        bounded(ctxSize, field: .ctxSize, label: "Context size")
        bounded(defaultTokens, field: .defaultTokens, label: "Default output tokens")
        bounded(threads, field: .threads, label: "Threads")
        if modelProfile.supportsManualPrefill {
            bounded(prefillChunk, field: .prefillChunk, label: "Prefill chunk")
        }
        bounded(powerPercent, field: .powerPercent, label: "Power limit")

        bounded(batchedSessions, field: .batchedSessions, label: "Resident sessions")
        if batchedSessions > 0 { bounded(mixedPrefillQuantum, field: .mixedPrefillQuantum, label: "Mixed prefill quantum") }
        if hasBatchedSessionMTPConflict(modelProfile: modelProfile) {
            errors[.batchedSessions] =
                "\(modelProfile.displayName) cannot run session batching and MTP together; turn off one of these features"
        }

        if qwenNGramsInRAM && modelProfile.isQwen && !modelProfile.supportsQwenNGramsInRAM(on: launchTarget) {
            errors[.qwenNGramsInRAM] = !launchTarget.serverSupportsQwenNGramsInRAM
                ? "This ds4-server cannot preload \(modelProfile.displayName) n-grams into RAM; update ds4-server or turn off n-gram preloading"
                : "This GGUF does not include native BF16 n-grams to preload into RAM"
        }

        if ssdStreamingEnabled {
            if modelProfile.isKnown && !modelProfile.supportsSSDStreaming(on: launchTarget) {
                if modelProfile.isSplitQwenModel {
                    errors[.ssdStreamingEnabled] = "Routed-expert SSD streaming requires a single-file GGUF; turn off SSD streaming or use a single-file \(modelProfile.displayName) GGUF"
                } else if modelProfile.isQwen && modelProfile.hasBF16Experts && launchTarget.serverStreamsQwenExperts {
                    errors[.ssdStreamingEnabled] = "This ds4-server cannot stream BF16 experts from SSD; update ds4-server, turn off SSD streaming, or use a quantized \(modelProfile.displayName) GGUF"
                } else if modelProfile.isQwen {
                    errors[.ssdStreamingEnabled] = "This ds4-server cannot stream \(modelProfile.displayName) from SSD; update ds4-server or turn off SSD streaming"
                } else {
                    errors[.ssdStreamingEnabled] = "SSD streaming is not supported for \(modelProfile.displayName)"
                }
            }
            if !ssdStreamingCacheExperts.isEmpty,
               let constraint = numericTextConstraint(for: .ssdStreamingCacheExperts, modelProfile: modelProfile),
               !constraint.contains(ssdStreamingCacheExperts) {
                errors[.ssdStreamingCacheExperts] = "Use \(constraint.rangeDescriptionInSentence), or leave blank for Automatic"
            }
            if modelProfile.isFullGLM {
                bounded(ssdStreamingFullLayers, field: .ssdStreamingFullLayers, label: "Full resident layers")
            }
            if !modelProfile.fillsSSDExpertCacheOnDemand {
                bounded(ssdStreamingPreloadExperts, field: .ssdStreamingPreloadExperts, label: "Preloaded experts")
            }
        }

        let usesSSDIncompatibleSupport =
            (mtpMode == .external && modelProfile.supportsExternalMTP) ||
            (mtpMode == .dspark && modelProfile.supportsDSpark &&
                !modelProfile.supportsDSparkWithSSDStreaming)
        if ssdStreamingEnabled && usesSSDIncompatibleSupport {
            let message = "SSD streaming cannot be used with Legacy MTP or DSpark; turn off one of these features"
            errors[.ssdStreamingEnabled] = message
            errors[.mtpMode] = message
        }

        if kvDiskEnabled {
            nonEmpty(kvDiskDir, field: .kvDiskDir, message: "Choose a KV cache directory")
            bounded(kvDiskSpaceMB, field: .kvDiskSpaceMB, label: "KV disk budget")
            bounded(kvCacheMinTokens, field: .kvCacheMinTokens, label: "Minimum cache tokens")
            if kvCacheColdMaxTokens < 0 {
                errors[.kvCacheColdMaxTokens] = "Cold-cache maximum must be 0 or greater"
            } else if kvCacheColdMaxTokens > 0 && kvCacheColdMaxTokens < kvCacheMinTokens {
                errors[.kvCacheColdMaxTokens] = "Cold-cache maximum must be 0 or at least the minimum cache size"
            }
            if kvCacheContinuedIntervalTokens < 0 {
                errors[.kvCacheContinuedIntervalTokens] = "Continued interval must be 0 or greater"
            }
            if kvCacheBoundaryTrimTokens < 0 {
                errors[.kvCacheBoundaryTrimTokens] = "Boundary trim must be 0 or greater"
            }
            if kvCacheBoundaryAlignTokens < 0 {
                errors[.kvCacheBoundaryAlignTokens] = "Boundary alignment must be 0 or greater"
            }
            bounded(kvCacheContinuedIntervalTokens, field: .kvCacheContinuedIntervalTokens, label: "Continued interval")
            bounded(kvCacheBoundaryTrimTokens, field: .kvCacheBoundaryTrimTokens, label: "Boundary trim")
            bounded(kvCacheBoundaryAlignTokens, field: .kvCacheBoundaryAlignTokens, label: "Boundary alignment")
            bounded(toolMemoryMaxIDs, field: .toolMemoryMaxIDs, label: "Tool-memory limit")
        }

        if modelProfile.isKnown {
            switch mtpMode {
            case .off:
                break
            case .embedded:
                if !modelProfile.supportsEmbeddedMTP {
                    errors[.mtpMode] = "The selected model does not contain embedded MTP weights"
                }
            case .external:
                if modelProfile.isFlashVisionExperimental {
                    errors[.mtpMode] = "Legacy MTP has no support GGUF for \(modelProfile.displayName). Use DSpark with its matching support GGUF."
                } else if modelProfile.isPro {
                    errors[.mtpMode] = "Legacy MTP has no support GGUF for \(modelProfile.displayName)"
                } else if !modelProfile.supportsExternalMTP {
                    errors[.mtpMode] = "Legacy MTP is available only for DeepSeek models"
                } else {
                    nonEmpty(mtpPath, field: .mtpPath, message: "Choose an MTP model file")
                    if !mtpPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        switch supportProfile.kind {
                        case .dspark:
                            errors[.mtpPath] = "This is a DSpark support GGUF. Select DSpark mode, or choose a legacy MTP support GGUF for Legacy MTP."
                        case .notSupportModel, .unrecognized:
                            errors[.mtpPath] = "Choose a legacy MTP support GGUF"
                        case .legacyMTP:
                            if !supportProfile.isCompatible(with: modelProfile) {
                                if let checkpoint = supportProfile.checkpointName {
                                    errors[.mtpPath] = "This legacy MTP support GGUF is built for the \(checkpoint) checkpoint. Choose the Flash 0731 legacy MTP GGUF."
                                } else {
                                    errors[.mtpPath] = "This legacy MTP support GGUF is not built for \(modelProfile.displayName). Choose the Flash 0731 legacy MTP GGUF."
                                }
                            }
                        case .unavailable:
                            break
                        }
                    }
                    bounded(mtpDraft, field: .mtpDraft, label: "MTP draft tokens")
                    if let constraint = decimalConstraint(for: .mtpMargin), !constraint.contains(mtpMargin) {
                        errors[.mtpMargin] = "MTP margin must be between \(constraint.minimum.groupedText) and \(constraint.maximum.groupedText)"
                    }
                }
            case .dspark:
                if modelProfile.isPro {
                    errors[.mtpMode] = "DSpark has no support GGUF for \(modelProfile.displayName)"
                } else if !modelProfile.supportsDSpark {
                    errors[.mtpMode] = "DSpark is available only for DeepSeek models"
                } else {
                    nonEmpty(mtpPath, field: .mtpPath, message: "Choose a DSpark support model")
                    if !mtpPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        switch supportProfile.kind {
                        case .legacyMTP:
                            errors[.mtpPath] = "This is a legacy MTP support GGUF. Choose a DSpark support GGUF, or select Legacy MTP mode to use this file."
                        case .notSupportModel, .unrecognized:
                            errors[.mtpPath] = "Choose a DSpark support GGUF"
                        case .dspark:
                            if !supportProfile.isCompatible(with: modelProfile) {
                                if modelProfile.isFlashVisionExperimental {
                                    errors[.mtpPath] = "This DSpark support GGUF is not built for \(modelProfile.displayName). Choose the Vision Experimental DSpark support GGUF."
                                } else if modelProfile.family == .deepSeek41 {
                                    errors[.mtpPath] = "This DSpark support GGUF is not built for \(modelProfile.displayName). Choose the DeepSeek V4.1 Flash DSpark support GGUF."
                                } else if let checkpoint = supportProfile.checkpointName {
                                    errors[.mtpPath] = "This DSpark support GGUF is built for the \(checkpoint) checkpoint. Choose the Flash 0731 DSpark support GGUF."
                                } else {
                                    errors[.mtpPath] = "This DSpark support GGUF is not built for \(modelProfile.displayName). Choose the Flash 0731 DSpark support GGUF."
                                }
                            }
                        case .unavailable:
                            break
                        }
                    }
                    if let confidence = dsparkConfidence,
                       let constraint = decimalConstraint(for: .dsparkConfidence),
                       !constraint.contains(confidence) {
                        errors[.dsparkConfidence] = "DSpark confidence must be between \(constraint.minimum.groupedText) and \(constraint.maximum.groupedText)"
                    }
                }
            }

            // A saved vision path is retained when another model is
            // selected, but it must not make that model invalid.
            if modelProfile.usesBuiltInVision(on: launchTarget) {
                bounded(qwenImageMaxTokens, field: .qwenImageMaxTokens, label: "Qwen image-token limit")
            } else if modelProfile.supportsVision && visionEnabled {
                let expected = "Choose a compatible \(modelProfile.displayName) vision GGUF"
                nonEmpty(visionPath, field: .visionPath, message: expected)
                if !visionPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let compatible = visionProfile.map { $0.isCompatible(with: modelProfile, on: launchTarget) }
                        ?? visionPathIsValid
                    if compatible == false {
                        errors[.visionPath] = visionCompatibilityError(
                            modelProfile: modelProfile,
                            visionProfile: visionProfile,
                            launchTarget: launchTarget
                        ) ?? expected
                    }
                }
                if modelProfile.family == .deepSeek41 && !modelProfile.hasVisualRouterBiases {
                    errors[.visionPath] = "This DeepSeek V4.1 GGUF lacks the visual router biases required for vision"
                }
                if modelProfile.isQwen {
                    bounded(qwenImageMaxTokens, field: .qwenImageMaxTokens, label: "Qwen image-token limit")
                }
            }
        }

        if !simulateUsedMemory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let constraint = numericTextConstraint(for: .simulateUsedMemory, modelProfile: modelProfile),
           !constraint.contains(simulateUsedMemory) {
            errors[.simulateUsedMemory] = "Use \(constraint.rangeDescriptionInSentence), such as 8 or 40GB"
        }

        if traceEnabled {
            nonEmpty(tracePath, field: .tracePath, message: "Choose a request trace file")
            let resolvedTrace = URL(fileURLWithPath: DS4ServerCommand.expandingTilde(tracePath))
                .standardizedFileURL.path
            let resolvedLog = URL(fileURLWithPath: DS4ServerCommand.expandingTilde(logPath))
                .standardizedFileURL.path
            if !tracePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                resolvedTrace == resolvedLog {
                errors[.tracePath] = "Trace and server log must use different files"
            }
        }

        return errors
    }

    private func visionCompatibilityError(
        modelProfile: DS4ModelProfile,
        visionProfile: DS4VisionProfile?,
        launchTarget: DS4LaunchTarget
    ) -> String? {
        guard modelProfile.family == .deepSeek41,
              let visionProfile,
              visionProfile.kind == .deepSeek41,
              visionProfile.projectionDimension == DS4Checkpoint.deepSeek41VisionProjection,
              let visionRevision = visionProfile.sourceRevision, !visionRevision.isEmpty
        else { return nil }

        if launchTarget.serverPinsDeepSeek41VisionRevision {
            if visionRevision.utf8.elementsEqual(DS4Checkpoint.deepSeek41OriginalVisionRevision.utf8) {
                return nil
            }
            return "This ds4-server build only accepts the original DeepSeek V4.1 Flash vision GGUF. Choose that encoder or update ds4-server."
        }
        guard let modelRevision = modelProfile.sourceRevision, !modelRevision.isEmpty else {
            return "This DeepSeek V4.1 Flash GGUF lacks the source revision metadata required to pair a vision encoder."
        }
        if !visionRevision.utf8.elementsEqual(modelRevision.utf8) {
            return "This DeepSeek V4.1 Flash vision GGUF is for a different checkpoint than the selected model. Choose the matching vision encoder."
        }
        return nil
    }

    var isValid: Bool { validationErrors().isEmpty }

    /// The first error in `Field` declaration order, which follows the pane
    /// order the user sees. A caller reporting a single message — the launch
    /// path — needs a stable choice; `Dictionary.values.first` would hand back
    /// a different error run to run for the same configuration.
    func firstValidationError(
        modelProfile: DS4ModelProfile = .unknown,
        supportProfile: DS4SupportProfile = .unavailable,
        visionPathIsValid: Bool? = nil,
        visionProfile: DS4VisionProfile? = nil,
        launchTarget: DS4LaunchTarget = .unknown
    ) -> String? {
        let errors = validationErrors(
            modelProfile: modelProfile,
            supportProfile: supportProfile,
            visionPathIsValid: visionPathIsValid,
            visionProfile: visionProfile,
            launchTarget: launchTarget
        )
        guard !errors.isEmpty else { return nil }
        return Field.allCases.lazy.compactMap { errors[$0] }.first
    }

    static func isValidSSDCacheExperts(_ value: String) -> Bool {
        DS4NumericTextConstraint(
            syntax: .expertCountOrGiB,
            countMaximum: DS4ConfigurationLimits.maxParserUnsignedInteger,
            gibMaximum: DS4ConfigurationLimits.maxGiB,
            sentinelDescription: "Blank = Automatic",
            source: "ds4 SSD parser"
        ).contains(value)
    }

    static func isValidMemoryBudget(_ value: String) -> Bool {
        DS4NumericTextConstraint(
            syntax: .gib,
            countMaximum: nil,
            gibMaximum: DS4ConfigurationLimits.maxGiB,
            sentinelDescription: "Blank = Off",
            source: "ds4 GiB parser"
        ).contains(value)
    }

    /// Give persisted file selections stable absolute identities and keep
    /// values inside engine ranges when loading an older or manually edited
    /// preference blob. Normal validation still reports other invalid values
    /// so the UI can explain them instead of hiding them.
    func normalized() -> Self {
        var config = self
        config.mtpDraft = min(DS4ConfigurationLimits.maxMTPDraft,
                              max(DS4ConfigurationLimits.minMTPDraft, config.mtpDraft))
        config.ssdStreamingCacheExperts = DS4NumericTextConstraint.commandLineText(config.ssdStreamingCacheExperts)
        config.simulateUsedMemory = DS4NumericTextConstraint.commandLineText(config.simulateUsedMemory)
        if !config.serverPath.isEmpty {
            config.serverPath = DS4ServerCommand.storingAbsolutePath(config.serverPath)
            let directory = DS4ServerCommand.serverDirectory(for: config.serverPath)
            config.modelPath = DS4ServerCommand.storingResourcePath(
                config.modelPath,
                relativeTo: directory
            )
            config.mtpPath = DS4ServerCommand.storingResourcePath(
                config.mtpPath,
                relativeTo: directory
            )
            config.visionPath = DS4ServerCommand.storingResourcePath(
                config.visionPath,
                relativeTo: directory
            )
        }
        return config
    }

    /// Copy profiles saved under a symlinked spelling to the key of the file
    /// the link names, now that `modelKey` follows links. Without this a
    /// profile saved for a link would be missed when the open panel returns
    /// the target. An entry already under the resolved key wins, and among
    /// several spellings of one file the first in sorted order does, so a
    /// load is deterministic. The original entries are retained for older
    /// builds, which still look them up by spelling. Keys whose file cannot
    /// be resolved stay as they are; `selectingModel` falls back to them.
    func resolvingModelProfileKeys() -> Self {
        var config = self
        for key in modelProfiles.keys.sorted() {
            guard let resolved = Self.realPath(key),
                  resolved != key,
                  config.modelProfiles[resolved] == nil
            else { continue }
            config.modelProfiles[resolved] = modelProfiles[key]
        }
        return config
    }

    /// Store the current effective values in the profile for the selected
    /// model. This also migrates a pre-profile configuration on first load.
    func storingCurrentModelProfile(as explicitKey: String? = nil) -> Self {
        var config = self
        let key = explicitKey ?? Self.modelKey(for: modelPath, serverPath: serverPath)
        if !key.isEmpty {
            config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        }
        return config
    }

    /// Return a draft for a newly selected model. Existing settings for that
    /// model are restored; a new model receives that family's defaults.
    func selectingModel(
        path: String,
        serverPath selectedServerPath: String? = nil,
        profile: DS4ModelProfile,
        storingCurrentAs currentKey: String? = nil
    ) -> Self {
        var config = storingCurrentModelProfile(as: currentKey)
        if let selectedServerPath {
            config.serverPath = selectedServerPath
        }
        config.modelPath = path
        let key = Self.modelKey(for: path, serverPath: config.serverPath)
        let unresolved = Self.unresolvedModelKey(for: path, serverPath: config.serverPath)
        if let saved = config.modelProfiles[key] {
            saved.applying(to: &config)
        } else if unresolved != key, let saved = config.modelProfiles[unresolved] {
            // Saved before keys followed symlinks, under the path as spelled.
            // Copy it forward to the resolved key and retain it, like the
            // legacy entry below: another spelling may still name it.
            saved.applying(to: &config)
        } else if let legacy = Self.legacyModelKey(for: path),
                  legacy != key,
                  let saved = config.modelProfiles[legacy] {
            // Older builds resolved relative profile keys against the app's
            // working directory instead of ds4-server's directory. Copy a
            // matching legacy entry forward, but retain it: it may also be a
            // legitimate absolute-path profile and cannot be removed safely.
            saved.applying(to: &config)
        } else {
            DS4TuningProfile.defaults(for: profile).applying(to: &config)
        }
        config.repairMTPMode(for: profile)
        config = config.migratingV41DSparkDefaultPath(for: profile.family)
        if !key.isEmpty {
            config.modelProfiles[key] = DS4TuningProfile(configuration: config)
        }
        return config
    }

    /// Discard only a model-specific mode that cannot apply to the newly
    /// selected main model. This repairs profiles written by older builds
    /// without disturbing valid tuning values or the separately remembered
    /// profile for any other model.
    private mutating func repairMTPMode(for profile: DS4ModelProfile) {
        switch profile.family {
        case .deepSeek:
            if mtpMode == .embedded ||
                (mtpMode == .external && !profile.supportsExternalMTP) ||
                (mtpMode == .dspark && !profile.supportsDSpark) {
                mtpMode = .off
            }
        case .qwen38, .qwen435B, .glm52, .glm53Full, .glm53Flash, .glm5Full,
             .mistral5Nano, .mistral5Flash, .mistral5:
            if mtpMode == .external || mtpMode == .dspark ||
                (mtpMode == .embedded && !profile.supportsEmbeddedMTP) {
                mtpMode = .off
            }
        case .deepSeek41:
            if mtpMode == .embedded || mtpMode == .external {
                mtpMode = .off
            }
        case .supportModel, .unknown:
            if mtpMode != .off { mtpMode = .off }
        }
    }

    /// Return a draft with a new speculative-decoding mode. Choosing DSpark
    /// for V4.1 moves a stored V4 Flash default to the V4.1 filename, so the
    /// path row shows the file that mode needs. Choosing another mode puts
    /// back the V4 Flash default that `saved` still holds for this model.
    func selectingMTPMode(
        _ mode: MTPMode,
        for profile: DS4ModelProfile,
        saved: Self
    ) -> Self {
        var config = self
        config.mtpMode = mode
        return config
            .migratingV41DSparkDefaultPath(for: profile.family)
            .restoringSavedDSparkDefaultPath(for: profile.family, saved: saved)
    }

    /// v0.0.12 used the V4 Flash DSpark filename as the default for every
    /// DeepSeek profile, and kept DSpark off for V4.1. Once DSpark is on for
    /// V4.1, move that exact shipped default to the V4.1 filename, while
    /// leaving any path the user chose unchanged.
    private func migratingV41DSparkDefaultPath(for family: DS4ModelFamily) -> Self {
        guard family == .deepSeek41, mtpMode == .dspark,
              namesResource(DS4TuningProfile.flashDSparkDefaultPath)
        else { return self }

        var migrated = self
        migrated.mtpPath = DS4ServerCommand.storingResourcePath(
            DS4TuningProfile.deepSeek41DSparkDefaultPath,
            relativeTo: DS4ServerCommand.serverDirectory(for: serverPath)
        )
        return migrated
    }

    /// The reverse of `migratingV41DSparkDefaultPath`: with DSpark off again,
    /// the V4.1 filename goes back to the V4 Flash default that `saved` holds
    /// for this model, so the draft matches the saved configuration.
    private func restoringSavedDSparkDefaultPath(
        for family: DS4ModelFamily,
        saved: Self
    ) -> Self {
        guard family == .deepSeek41, mtpMode != .dspark,
              namesResource(DS4TuningProfile.deepSeek41DSparkDefaultPath)
        else { return self }

        let key = Self.modelKey(for: modelPath, serverPath: serverPath)
        let savedPath = Self.modelKey(for: saved.modelPath, serverPath: saved.serverPath) == key
            ? saved.mtpPath
            : saved.modelProfiles[key]?.mtpPath
        guard let savedPath else { return self }

        var restored = self
        restored.mtpPath = savedPath
        return restored.namesResource(DS4TuningProfile.flashDSparkDefaultPath) ? restored : self
    }

    /// Whether `mtpPath` names `path` once both are resolved against
    /// ds4-server's working directory.
    private func namesResource(_ path: String) -> Bool {
        let directory = DS4ServerCommand.serverDirectory(for: serverPath)
        return DS4ServerCommand.storingResourcePath(mtpPath, relativeTo: directory) ==
            DS4ServerCommand.storingResourcePath(path, relativeTo: directory)
    }

    /// Canonical identity for a configured model. Relative model paths are
    /// resolved against ds4-server's working directory, matching inspection
    /// and launch rather than the menu app's unrelated working directory.
    ///
    /// Symlinks are followed, so a link and its target share one profile:
    /// the open panel returns the target, while a configuration may name the
    /// link. A file that cannot be resolved — missing, or on an unmounted
    /// volume — keeps its unresolved key, which is also the profile lookup's
    /// fallback once the file is back.
    static func modelKey(for path: String, serverPath: String) -> String {
        let unresolved = unresolvedModelKey(for: path, serverPath: serverPath)
        guard !unresolved.isEmpty else { return unresolved }
        return realPath(unresolved) ?? unresolved
    }

    /// The path with every symlink followed, or nil when any component is
    /// missing.
    private static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// The file a ds4-server path names, for recognising two spellings of one
    /// executable. Comparison only: the stored server path keeps its link,
    /// because the launched server's working directory is the folder that
    /// path names and relative resource paths resolve against it.
    static func serverKey(for path: String) -> String {
        let absolute = DS4ServerCommand.storingAbsolutePath(path)
        guard !absolute.isEmpty else { return absolute }
        return realPath(absolute) ?? absolute
    }

    /// How a recent-selection list tells two spellings of one file apart:
    /// the profile key for GGUFs, which resolves relative paths against
    /// `serverPath`, and `serverKey` for the executable.
    static func recentFileKey(
        field: RecentSelections.Field,
        serverPath: String
    ) -> (String) -> String {
        switch field {
        case .server:
            return { serverKey(for: $0) }
        case .model, .vision, .dspark, .legacyMTP:
            return { modelKey(for: $0, serverPath: serverPath) }
        }
    }

    /// Whether a remembered path can be offered again.
    enum RecentPathAvailability: Equatable {
        case available
        /// The path cannot currently be used, including when an access
        /// error prevents checking the file.
        case unusable
        /// The path leads onto a volume under /Volumes that is not mounted.
        /// The file may well come back, so the entry stays.
        case volumeNotMounted
        /// Gone from a mounted file system. The entry is hidden and dropped
        /// at the next Apply.
        case missing
    }

    static func recentPathAvailability(
        _ path: String,
        field: RecentSelections.Field,
        serverPath: String
    ) -> RecentPathAvailability {
        let resolved: String
        switch field {
        case .server:
            resolved = DS4ServerCommand.storingAbsolutePath(path)
            if FileManager.default.isExecutableRegularFile(atPath: resolved) {
                return .available
            }
        case .model, .vision, .dspark, .legacyMTP:
            resolved = DS4ServerCommand.resolving(
                path,
                relativeTo: DS4ServerCommand.serverDirectory(for: serverPath)
            )
            if FileManager.default.isReadableRegularFile(atPath: resolved) {
                return .available
            }
        }
        var attributes = stat()
        if stat(resolved, &attributes) == 0 { return .unusable }
        let failure = errno
        // fileExists also returns false for access errors. Only confirmed
        // absence may remove a remembered path; other failures can recover.
        guard failure == ENOENT || failure == ENOTDIR else { return .unusable }
        return isOnUnmountedVolume(resolved) ? .volumeNotMounted : .missing
    }

    /// Follow `path` through every symlink that exists, dangling or not, so a
    /// link into an unmounted volume is recognised by where it points. Only
    /// the /Volumes mount point decides: a folder left behind there by an
    /// unclean eject is not a mounted volume.
    private static func isOnUnmountedVolume(_ path: String) -> Bool {
        var remaining = Array((path as NSString).pathComponents.dropFirst())
        var current = "/"
        var followed = 0
        while !remaining.isEmpty {
            let component = remaining.removeFirst()
            if component == "." { continue }
            if component == ".." {
                // Every link so far has been followed, so the parent here is
                // the real one.
                current = (current as NSString).deletingLastPathComponent
                continue
            }
            let next = (current as NSString).appendingPathComponent(component)
            if followed < 32,
               let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next) {
                followed += 1
                let absolute = target.hasPrefix("/")
                    ? target
                    : (current as NSString).appendingPathComponent(target)
                remaining = Array((absolute as NSString).pathComponents.dropFirst()) + remaining
                current = "/"
                continue
            }
            current = next
        }
        let components = (current as NSString).pathComponents
        guard components.count > 2, components[1] == "Volumes" else { return false }
        let mountPoint = URL(fileURLWithPath: "/Volumes")
            .appendingPathComponent(components[2], isDirectory: true)
        let isVolume = try? mountPoint.resourceValues(forKeys: [.isVolumeKey]).isVolume
        return isVolume != true
    }

    /// Key shape used before symlinks were followed: the server-relative
    /// path, standardized but naming whatever link the path spells. This
    /// exists as a read fallback for persisted profiles and as the key of a
    /// file that cannot be resolved.
    private static func unresolvedModelKey(for path: String, serverPath: String) -> String {
        let directory = DS4ServerCommand.serverDirectory(for: serverPath)
        let resolved = DS4ServerCommand.resolving(path, relativeTo: directory)
        guard !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        return URL(fileURLWithPath: resolved).standardizedFileURL.path
    }

    /// Key shape used before server-relative resolution was introduced. This
    /// exists only as a read fallback for persisted profiles.
    private static func legacyModelKey(for path: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

// MARK: - Tuning defaults

extension ServerConfiguration.Config {
    /// Return this configuration with ds4-server tuning and feature settings
    /// restored to their built-in defaults. User-selected application, model,
    /// endpoint, resource-path, and diagnostic settings are preserved. With
    /// `saved`, a mode change made by the defaults follows the same DSpark
    /// path rule as `selectingMTPMode`.
    func restoringTuningDefaults(
        for profile: DS4ModelProfile = .unknown,
        saved: Self? = nil
    ) -> Self {
        var defaults = Self()
        defaults.serverPath = serverPath
        defaults.modelPath = modelPath
        defaults.host = host
        defaults.port = port
        defaults.corsEnabled = corsEnabled
        defaults.kvDiskDir = kvDiskDir
        defaults.traceEnabled = traceEnabled
        defaults.tracePath = tracePath
        defaults.logPath = logPath
        defaults.logMaxSizeMB = logMaxSizeMB
        defaults.launchAtLogin = launchAtLogin
        defaults.modelProfiles = modelProfiles
        DS4TuningProfile.defaults(for: profile).applying(to: &defaults)
        // Resource paths are user-selected model settings, not tuning values.
        defaults.mtpPath = mtpPath
        defaults.visionPath = visionPath
        if let saved {
            defaults = defaults.selectingMTPMode(defaults.mtpMode, for: profile, saved: saved)
        }
        let key = Self.modelKey(for: modelPath, serverPath: serverPath)
        if !key.isEmpty {
            defaults.modelProfiles[key] = DS4TuningProfile(configuration: defaults)
        }
        return defaults
    }
}

// MARK: - Lenient Config decoding

extension ServerConfiguration.Config {
    /// Missing keys from older builds fall back to the current defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var cfg = Self()
        cfg.serverPath = try c.decodeIfPresent(String.self, forKey: .serverPath) ?? cfg.serverPath
        cfg.modelPath = try c.decodeIfPresent(String.self, forKey: .modelPath) ?? cfg.modelPath
        cfg.host = try c.decodeIfPresent(String.self, forKey: .host) ?? cfg.host
        cfg.port = try c.decodeIfPresent(Int.self, forKey: .port) ?? cfg.port
        cfg.defaultTokens = try c.decodeIfPresent(Int.self, forKey: .defaultTokens) ?? cfg.defaultTokens
        cfg.ctxSize = try c.decodeIfPresent(Int.self, forKey: .ctxSize) ?? cfg.ctxSize
        cfg.threads = try c.decodeIfPresent(Int.self, forKey: .threads) ?? cfg.threads
        cfg.powerPercent = try c.decodeIfPresent(Int.self, forKey: .powerPercent) ?? cfg.powerPercent
        cfg.prefillChunk = try c.decodeIfPresent(Int.self, forKey: .prefillChunk) ?? cfg.prefillChunk
        cfg.warmWeights = try c.decodeIfPresent(Bool.self, forKey: .warmWeights) ?? cfg.warmWeights
        cfg.quality = try c.decodeIfPresent(Bool.self, forKey: .quality) ?? cfg.quality
        cfg.corsEnabled = try c.decodeIfPresent(Bool.self, forKey: .corsEnabled) ?? cfg.corsEnabled
        cfg.batchedSessions = try c.decodeIfPresent(Int.self, forKey: .batchedSessions) ?? cfg.batchedSessions
        cfg.mixedPrefillQuantum = try c.decodeIfPresent(Int.self, forKey: .mixedPrefillQuantum) ?? cfg.mixedPrefillQuantum
        cfg.ssdStreamingEnabled = try c.decodeIfPresent(Bool.self, forKey: .ssdStreamingEnabled) ?? cfg.ssdStreamingEnabled
        cfg.ssdStreamingCold = try c.decodeIfPresent(Bool.self, forKey: .ssdStreamingCold) ?? cfg.ssdStreamingCold
        cfg.ssdStreamingCacheExperts = try c.decodeIfPresent(String.self, forKey: .ssdStreamingCacheExperts) ?? cfg.ssdStreamingCacheExperts
        cfg.ssdStreamingFullLayers = try c.decodeIfPresent(Int.self, forKey: .ssdStreamingFullLayers) ?? cfg.ssdStreamingFullLayers
        cfg.ssdStreamingPreloadExperts = try c.decodeIfPresent(Int.self, forKey: .ssdStreamingPreloadExperts) ?? cfg.ssdStreamingPreloadExperts
        cfg.kvDiskEnabled = try c.decodeIfPresent(Bool.self, forKey: .kvDiskEnabled) ?? cfg.kvDiskEnabled
        cfg.kvDiskDir = try c.decodeIfPresent(String.self, forKey: .kvDiskDir) ?? cfg.kvDiskDir
        cfg.kvDiskSpaceMB = try c.decodeIfPresent(Int.self, forKey: .kvDiskSpaceMB) ?? cfg.kvDiskSpaceMB
        cfg.kvCacheMinTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheMinTokens) ?? cfg.kvCacheMinTokens
        cfg.kvCacheColdMaxTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheColdMaxTokens) ?? cfg.kvCacheColdMaxTokens
        cfg.kvCacheContinuedIntervalTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheContinuedIntervalTokens) ?? cfg.kvCacheContinuedIntervalTokens
        cfg.kvCacheBoundaryTrimTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheBoundaryTrimTokens) ?? cfg.kvCacheBoundaryTrimTokens
        cfg.kvCacheBoundaryAlignTokens = try c.decodeIfPresent(Int.self, forKey: .kvCacheBoundaryAlignTokens) ?? cfg.kvCacheBoundaryAlignTokens
        cfg.kvCacheRejectDifferentQuant = try c.decodeIfPresent(Bool.self, forKey: .kvCacheRejectDifferentQuant) ?? cfg.kvCacheRejectDifferentQuant
        cfg.disableExactDSMLToolReplay = try c.decodeIfPresent(Bool.self, forKey: .disableExactDSMLToolReplay) ?? cfg.disableExactDSMLToolReplay
        cfg.toolMemoryMaxIDs = try c.decodeIfPresent(Int.self, forKey: .toolMemoryMaxIDs) ?? cfg.toolMemoryMaxIDs
        cfg.mtpPath = try c.decodeIfPresent(String.self, forKey: .mtpPath) ?? cfg.mtpPath
        cfg.qwenMTPDepth = try c.decodeIfPresent(QwenMTPDepth.self, forKey: .qwenMTPDepth) ?? cfg.qwenMTPDepth
        cfg.qwenYarnFactor = try c.decodeIfPresent(QwenYarnFactor.self, forKey: .qwenYarnFactor) ?? cfg.qwenYarnFactor
        cfg.qwenImageMaxTokens = try c.decodeIfPresent(Int.self, forKey: .qwenImageMaxTokens) ?? cfg.qwenImageMaxTokens
        cfg.qwenNGramsInRAM = try c.decodeIfPresent(Bool.self, forKey: .qwenNGramsInRAM) ?? cfg.qwenNGramsInRAM
        cfg.mtpDraft = try c.decodeIfPresent(Int.self, forKey: .mtpDraft) ?? cfg.mtpDraft
        cfg.mtpMargin = try c.decodeIfPresent(Double.self, forKey: .mtpMargin) ?? cfg.mtpMargin
        if let mode = try c.decodeIfPresent(MTPMode.self, forKey: .mtpMode) {
            cfg.mtpMode = mode
        } else if let oldEnabled = try decoder.container(keyedBy: LegacyCodingKey.self)
            .decodeIfPresent(Bool.self, forKey: .mtpEnabled) {
            // Before model-aware profiles, true meant an external support
            // model. Preserve that meaning while correcting the command shape.
            cfg.mtpMode = oldEnabled ? .external : .off
        }
        cfg.visionPath = try c.decodeIfPresent(String.self, forKey: .visionPath) ?? cfg.visionPath
        cfg.visionEnabled = try c.decodeIfPresent(Bool.self, forKey: .visionEnabled)
            ?? !cfg.visionPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        cfg.mtpTiming = try c.decodeIfPresent(Bool.self, forKey: .mtpTiming) ?? cfg.mtpTiming
        cfg.mtpExactSampling = try c.decodeIfPresent(Bool.self, forKey: .mtpExactSampling) ?? cfg.mtpExactSampling
        if c.contains(.dsparkConfidence) {
            cfg.dsparkConfidence = try c.decode(Double?.self, forKey: .dsparkConfidence)
        }
        cfg.dsparkStrict = try c.decodeIfPresent(Bool.self, forKey: .dsparkStrict) ?? cfg.dsparkStrict
        cfg.simulateUsedMemory = try c.decodeIfPresent(String.self, forKey: .simulateUsedMemory) ?? cfg.simulateUsedMemory
        cfg.modelProfiles = try c.decodeIfPresent([String: DS4TuningProfile].self, forKey: .modelProfiles) ?? cfg.modelProfiles
        if let savedTracePath = try c.decodeIfPresent(String.self, forKey: .tracePath) {
            let wasEnabled = !savedTracePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            cfg.tracePath = wasEnabled ? savedTracePath : cfg.tracePath
            cfg.traceEnabled = try c.decodeIfPresent(Bool.self, forKey: .traceEnabled) ?? wasEnabled
        } else {
            cfg.traceEnabled = try c.decodeIfPresent(Bool.self, forKey: .traceEnabled)
                ?? cfg.traceEnabled
        }
        cfg.logPath = try c.decodeIfPresent(String.self, forKey: .logPath) ?? cfg.logPath
        cfg.logMaxSizeMB = try c.decodeIfPresent(Int.self, forKey: .logMaxSizeMB) ?? cfg.logMaxSizeMB
        cfg.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? cfg.launchAtLogin
        self = cfg
    }

    private enum LegacyCodingKey: String, CodingKey {
        case mtpEnabled
    }
}
