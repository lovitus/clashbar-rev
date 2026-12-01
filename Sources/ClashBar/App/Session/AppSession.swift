import AppKit
import Foundation
import SwiftUI

private final class ProcessLogCoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private let maxPendingChunks = 80
    private let maxMessageCharacters = 4096
    private let flushDelayNanoseconds: UInt64 = 150_000_000
    private var pending: [String] = []
    private var scheduled = false
    private var dropped = 0

    func enqueue(
        _ rawMessage: String,
        flush: @escaping @MainActor @Sendable ([String]) -> Void)
    {
        let message = Self.normalizedMessage(rawMessage, limit: self.maxMessageCharacters)
        guard !message.isEmpty else { return }

        var shouldSchedule = false
        self.lock.withLock {
            if self.pending.last == message {
                self.dropped += 1
            } else if self.pending.count < self.maxPendingChunks {
                self.pending.append(message)
            } else {
                self.dropped += 1
                self.pending[self.pending.count - 1] = message
            }

            if !self.scheduled {
                self.scheduled = true
                shouldSchedule = true
            }
        }

        guard shouldSchedule else { return }
        let delay = self.flushDelayNanoseconds
        Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                try? await Task.sleep(nanoseconds: delay)
                flush(self.drain())
            } while self.lock.withLock({
                if !self.pending.isEmpty { return true }
                self.scheduled = false
                return false
            })
        }
    }

    private func drain() -> [String] {
        self.lock.withLock {
            var messages = self.pending
            if self.dropped > 0 {
                messages.append("[mihomo log] suppressed \(self.dropped) repeated or excess messages")
            }
            self.pending.removeAll(keepingCapacity: true)
            self.dropped = 0
            return messages
        }
    }

    private static func normalizedMessage(_ rawMessage: String, limit: Int) -> String {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: limit)
        return "\(trimmed[..<endIndex])... [truncated]"
    }
}

@MainActor
final class AppSession: ObservableObject {
    @Published var statusText: String = "Stopped" {
        didSet { self.refreshMenuBarDisplaySnapshotIfNeeded() }
    }

    @Published var version: String = "-"
    @Published var controller: String = "127.0.0.1:9090"
    @Published var externalControllerDisplay: String = "127.0.0.1:9090"
    var localExternalControllerDisplay: String = "127.0.0.1:9090"
    @Published var controllerUIURL: String = "http://127.0.0.1:9090/ui"
    @Published var controllerSecret: String?

    @Published var traffic = TrafficSnapshot(up: 0, down: 0) {
        didSet { self.refreshMenuBarDisplaySnapshotIfNeeded() }
    }

    @Published var memory = MemorySnapshot(inuse: 0)
    @Published var displayUpTotal: Int64 = 0
    @Published var displayDownTotal: Int64 = 0
    @Published var trafficHistoryUp: [Int64] = []
    @Published var trafficHistoryDown: [Int64] = []

    var connectionsCount: Int {
        self.connectionsStore.connectionsCount
    }

    var connections: [ConnectionSummary] {
        self.connectionsStore.connections
    }

    let connectionsStore = ConnectionsStore()

    @Published var currentMode: CoreMode = .rule
    @Published var logLevel: String = "info"
    @Published var port: Int?
    @Published var socksPort: Int?
    @Published var redirPort: Int?
    @Published var tproxyPort: Int?
    @Published var mixedPort: Int = 7890

    @Published var mihomoBinaryPath: String = "-"
    @Published var selectedConfigName: String = "-"
    @Published var configDirectoryPath: String = "-"
    @Published var availableConfigFileNames: [String] = []
    @Published var configMenuStatusSubtitleByName: [String: String] = [:]
    @Published var remoteConfigUpdateInFlightNames: Set<String> = []
    @Published var remoteConfigUpdateFeedbackByName: [String: Bool] = [:]
    @Published var remoteConfigAutoUpdatePolicyByName: [String: RemoteConfigAutoUpdatePolicy] = [:]

    @Published var proxyGroups: [ProxyGroup] = []
    @Published var groupLatencyLoading: Set<String> = []
    @Published var proxyLatencyTesting: Set<ProxyLatencyTestKey> = []
    var proxyPresentationGeneration = 0
    @Published var groupLatencies: [String: [String: Int]] = [:]
    @Published var proxyHistoryLatestDelay: [String: Int] = [:]
    @Published var proxyNodeTypes: [String: String] = [:]

    @Published var providerProxyCount: Int = 0
    @Published var providerRuleCount: Int = 0
    @Published var rulesCount: Int = 0
    @Published var proxyProvidersDetail: [String: ProviderDetail] = [:] {
        didSet {
            self.sortedProxyProviderNames = self.proxyProvidersDetail.keys.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
        }
    }

    private(set) var sortedProxyProviderNames: [String] = []
    @Published var providerUpdating: Set<String> = []
    @Published var ruleProviders: [String: ProviderDetail] = [:]
    @Published var ruleItems: [RuleItem] = []
    @Published var isRuleProvidersRefreshing: Bool = false

    @Published var isSystemProxyEnabled: Bool = false
    @Published var systemProxyHelperState: SystemProxyHelperRuntimeState = .unknown
    @Published var systemProxyHelperActionState: SystemProxyHelperActionState = .idle
    @Published var systemProxyHelperIssue: SystemProxyHelperIssue = .none
    @Published var systemProxyHelperFailureMessage: String?
    @Published var systemProxyHelperActionInFlight: Bool = false
    @Published var systemProxyInlineIssue: SystemProxyInlineIssue?
    @Published var systemProxyActiveDisplay: String?
    var isSystemProxyActiveNonLocal: Bool {
        guard let display = systemProxyActiveDisplay,
              let host = self.hostFromSystemProxyDisplay(display)?
                  .trimmingCharacters(in: .whitespacesAndNewlines)
                  .lowercased()
        else { return false }
        return host != "127.0.0.1" && host != "localhost" && host != "::1"
    }

    @Published var isProxySyncing: Bool = false
    @Published var isTunEnabled: Bool = false
    @Published var runtimeTunStack: TunStack?
    @Published var isTunSyncing: Bool = false

    @Published var apiStatus: APIHealth = .unknown {
        didSet { self.refreshMenuBarDisplaySnapshotIfNeeded() }
    }

    @Published var errorLogs: [AppErrorLogEntry] = []
    @Published var startupErrorMessage: String?
    @Published var coreActionState: CoreActionState = .idle {
        didSet {
            if self.coreActionState == .idle, self.pendingConfigChangeRestart { self.scheduleConfigDirectoryCheck() }
        }
    }

    @Published var coreUpgradeState: CoreUpgradeState = .idle
    @Published var geoUpdateClient: MihomoAPIClient?
    var isUpdatingGeo: Bool {
        self.geoUpdateClient != nil && self.geoUpdateClient === self.apiClient
    }

    @Published var providerRefreshStatus: ProviderRefreshStatus = .idle
    @Published var uiLanguage: AppLanguage = .zhHans
    @Published var appearanceMode: AppAppearanceMode = .system
    @Published var isPanelPresented: Bool = false
    @Published var activeMenuTab: RootTab = .proxy
    @Published var launchAtLoginEnabled: Bool = false
    @Published var launchAtLoginErrorMessage: String?
    @Published var latestAppReleaseInfo: AppReleaseInfo?
    @Published private(set) var menuBarDisplaySnapshot = MenuBarDisplay(
        mode: .iconOnly,
        symbolName: "bolt.slash.circle",
        speedLines: nil,
        isRunning: false)

    @Published var settingsAllowLan: Bool = false
    @Published var settingsIPv6: Bool = false
    @Published var settingsTCPConcurrent: Bool = false
    @Published var settingsLogLevel: String = ConfigLogLevel.info.rawValue
    @Published var settingsPort: String = "0"
    @Published var settingsSocksPort: String = "0"
    @Published var settingsMixedPort: String = "7890"
    @Published var settingsRedirPort: String = "0"
    @Published var settingsTProxyPort: String = "0"

    @Published var settingsSyncingKey: String?
    var isCoreSettingSyncing: Bool {
        self.settingsSyncingKey != nil
    }

    @Published var settingsErrorMessage: String?
    @Published var settingsSavedMessage: String?
    var lastSyncedEditableSettings: EditableSettingsSnapshot?
    var preserveLocalSettingsOnNextSync = false
    var pendingConfigSwitchOverlaySettings: EditableSettingsSnapshot?
    var pendingAppLaunchOverlaySettings: EditableSettingsSnapshot?
    var suppressSettingsPersistence = false

    var runtimeVisualStatus: RuntimeVisualStatus {
        let normalized = self.statusText.lowercased()
        if normalized == "starting" { return .starting }
        if normalized == "failed" { return .failed }

        let running = self.coreRepository.isRunning || normalized == "running"
        if running {
            switch self.apiStatus {
            case .healthy:
                return .runningHealthy
            case .failed:
                return .failed
            case .degraded, .unknown:
                return .runningDegraded
            }
        }
        return .stopped
    }

    var runtimeStatusText: String {
        switch self.runtimeVisualStatus {
        case .starting: tr("app.runtime.starting")
        case .runningHealthy, .runningDegraded: tr("app.runtime.running")
        case .failed: tr("app.runtime.failed")
        case .stopped: tr("app.runtime.stopped")
        }
    }

    var isExternalControllerWildcardIPv4: Bool {
        guard let host = self.controllerHost(from: self.externalControllerDisplay) else {
            return false
        }
        return host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "0.0.0.0"
    }

    // DRY: unify "running" checks across AppSession and extensions.
    var isRuntimeRunning: Bool {
        self.coreRepository.isRunning || self.statusText.caseInsensitiveCompare("running") == .orderedSame
    }

    var menuBarSymbolName: String {
        switch self.runtimeVisualStatus {
        case .runningHealthy:
            "bolt.horizontal.circle.fill"
        case .runningDegraded:
            "bolt.horizontal.circle"
        case .starting:
            "clock.arrow.circlepath"
        case .failed:
            "exclamationmark.triangle.fill"
        case .stopped:
            "bolt.slash.circle"
        }
    }

    private func hostFromSystemProxyDisplay(_ display: String) -> String? {
        let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("["),
           let closing = trimmed.firstIndex(of: "]"),
           trimmed.index(after: closing) < trimmed.endIndex,
           trimmed[trimmed.index(after: closing)] == ":"
        {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
        }

        guard let separator = trimmed.lastIndex(of: ":") else {
            return nil
        }
        return String(trimmed[..<separator])
    }

    var statusBarDisplayMode: StatusBarDisplayMode {
        get { StatusBarDisplayMode(rawValue: self.statusBarDisplayModeRaw) ?? .iconOnly }
        set {
            guard self.statusBarDisplayModeRaw != newValue.rawValue else { return }
            self.statusBarDisplayModeRaw = newValue.rawValue
            self.refreshMenuBarDisplaySnapshotIfNeeded()
            self.updateDataAcquisitionPolicy()
            if newValue != .iconOnly {
                self.flushPendingTrafficSnapshotIfNeeded(immediately: true)
            }
        }
    }

    var menuBarSpeedLines: MenuBarSpeedLines {
        guard self.isRuntimeRunning else { return .zero }

        let up = self.compactMenuBarRate(max(0, self.traffic.up))
        let down = self.compactMenuBarRate(max(0, self.traffic.down))
        return MenuBarSpeedLines(up: "\(up)↑", down: "\(down)↓")
    }

    private var computedMenuBarDisplay: MenuBarDisplay {
        let running = self.isRuntimeRunning
        switch self.statusBarDisplayMode {
        case .iconOnly:
            return MenuBarDisplay(
                mode: .iconOnly,
                symbolName: self.menuBarSymbolName,
                speedLines: nil,
                isRunning: running)
        case .iconAndSpeed:
            return MenuBarDisplay(
                mode: .iconAndSpeed,
                symbolName: self.menuBarSymbolName,
                speedLines: self.menuBarSpeedLines,
                isRunning: running)
        case .speedOnly:
            return MenuBarDisplay(
                mode: .speedOnly,
                symbolName: nil,
                speedLines: self.menuBarSpeedLines,
                isRunning: running)
        }
    }

    func compactMenuBarRate(_ bytesPerSecond: Int64) -> String {
        let normalizedBytes = max(0, bytesPerSecond)
        if normalizedBytes == 0 {
            return "0K"
        }

        var value = Double(normalizedBytes) / 1024
        let units = ["K", "M", "G", "T"]
        var unitIndex = 0

        while value >= 1000, unitIndex < units.count - 1 {
            value /= 1024
            unitIndex += 1
        }

        let integer = min(999, max(1, Int(value)))
        return "\(integer)\(units[unitIndex])"
    }

    func refreshMenuBarDisplaySnapshotIfNeeded() {
        let next = self.computedMenuBarDisplay
        guard next != self.menuBarDisplaySnapshot else { return }
        self.menuBarDisplaySnapshot = next
    }

    var isRemoteTarget: Bool {
        !self.remoteMachineStore.activeTarget.isLocal
    }

    var isModeSwitchEnabled: Bool {
        (self.isRemoteTarget || self.coreRepository.isRunning) && self.apiStatus == .healthy
    }

    var isTunToggleEnabled: Bool {
        (self.isRemoteTarget || self.isRuntimeRunning) && !self.isCoreActionProcessing && !self.isTunSyncing
    }

    var autoStartCoreEnabled: Bool {
        get { self.autoStartCore }
        set { self.autoStartCore = newValue }
    }

    var autoManageCoreOnNetworkChangeEnabled: Bool {
        get { self.autoCoreControlOnNetworkChange }
        set {
            guard self.autoCoreControlOnNetworkChange != newValue else { return }
            self.autoCoreControlOnNetworkChange = newValue
            self.updateNetworkReachabilityMonitoringState()
        }
    }

    var coreMemoryControlLevel: CoreMemoryControlLevel {
        get { CoreMemoryControlLevel(rawValue: self.coreMemoryControlLevelRaw) ?? .off }
        set {
            guard self.coreMemoryControlLevelRaw != newValue.rawValue else { return }
            self.coreMemoryControlLevelRaw = newValue.rawValue
            self.updateDataAcquisitionPolicy()
        }
    }

    var shouldForceMemoryStreamInBackground: Bool {
        !self.isRemoteTarget && self.coreRepository.isRunning && self.coreMemoryControlLevel != .off
    }

    var isCoreActionProcessing: Bool {
        self.coreActionState != .idle
    }

    var primaryCoreActionLabel: String {
        if self.isCoreActionProcessing { return tr("app.primary.processing") }
        return self.isRuntimeRunning ? tr("app.primary.restart") : tr("app.primary.start")
    }

    var primaryCoreActionIconName: String {
        if self.isCoreActionProcessing { return "hourglass" }
        return self.isRuntimeRunning ? "arrow.clockwise" : "play.fill"
    }

    var isPrimaryCoreActionEnabled: Bool {
        !self.isCoreActionProcessing
    }

    let processManager: any MihomoControlling
    let coreRepository: any CoreRepository
    let configRepository: any ConfigRepository
    let systemProxyRepository: any SystemProxyRepository
    let tunPermissionRepository: any TunPermissionRepository
    let launchAtLoginRepository: any LaunchAtLoginRepository
    let workingDirectoryManager: WorkingDirectoryManager
    let networkReachabilityMonitor: NetworkReachabilityMonitor
    let clipboardRepository: any ClipboardRepository
    let remoteMachineStore: RemoteMachineStore
    let streamClock: any StreamClock
    let streamJitterSource: any StreamJitterSource
    let trafficLoopMonitor = TrafficLoopMonitor()
    var apiClient: MihomoAPIClient?
    var modeSwitchTransportOverride: MihomoAPITransporting?
    var settingsPatchTransportOverride: MihomoAPITransporting?

    var mediumFrequencyTask: Task<Void, Never>?
    var lowFrequencyTask: Task<Void, Never>?
    var streamReceiveTasks: [StreamKind: Task<Void, Never>] = [:]
    var streamReconnectTasks: [StreamKind: Task<Void, Never>] = [:]
    var streamWebSocketTasks: [StreamKind: any StreamWebSocketTasking] = [:]
    var streamLifecycleStates: [StreamKind: StreamLifecycleState] = [:]
    var streamLastDisconnectLogAt: [String: Date] = [:]
    var streamLastDisconnectLogMessage: [String: String] = [:]
    var proxyPortsAutoSaveTask: Task<Void, Never>?
    var settingsFeedbackClearTask: Task<Void, Never>?
    var providerRefreshTask: Task<Void, Never>?
    var networkAutoStopTask: Task<Void, Never>?
    var networkAutoStartTask: Task<Void, Never>?
    var deferredEditableSettingsOverlayTask: Task<Void, Never>?
    var coreUpgradeFeedbackClearTask: Task<Void, Never>?
    var configDirectoryMonitorTask: Task<Void, Never>?
    var configDirectoryWatch: ConfigFileWatch?
    var selectedConfigWatch: ConfigFileWatch?
    var trafficDecodeTask: Task<Void, Never>?
    var trafficLoopObservationTask: Task<Void, Never>?
    var trafficLoopRecoveryTask: Task<Void, Never>?
    var trafficLoopProtectionGeneration: UInt64 = 0
    var currentTunDeviceName: String?
    var mihomoLogFlushTask: Task<Void, Never>?
    var providerRefreshGeneration: Int = 0
    var lastTrafficSampleAt: Date?
    var lastTrafficDecodeAt: Date = .distantPast
    var pendingTrafficPayload: Data?
    var pendingMihomoLogs: [AppErrorLogEntry] = []
    var modeSwitchInFlight = false
    var activatedTabRefreshGeneration: Int = 0
    var selectedConfigMonitorSignature: String?
    var pendingConfigChangeRestart = false
    var isLatestAppReleaseCheckInFlight = false
    var lastAppReleaseCheckAt: Date?
    let appReleaseCheckInterval: TimeInterval = 60 * 60

    let defaults = UserDefaults.standard
    @AppStorage("clashbar.auto.start.core") private var autoStartCore: Bool = false
    @AppStorage("clashbar.auto.core.network.recovery") private var autoCoreControlOnNetworkChange: Bool = true
    @AppStorage("clashbar.core.memory.control.level") private var coreMemoryControlLevelRaw: String =
        CoreMemoryControlLevel.off.rawValue
    @AppStorage("clashbar.statusbar.display.mode") private var statusBarDisplayModeRaw: String = StatusBarDisplayMode
        .iconOnly.rawValue
    @AppStorage("clashbar.proxy.node.hide_unavailable") var hideUnavailableProxyNodes: Bool = false
    let selectedConfigKey = "clashbar.config.selected.filename"
    let legacySelectedConfigKey = "clashbar.config.selected"
    let remoteConfigSourcesKey = "clashbar.config.remote.sources.v1"
    let remoteConfigLastCheckSucceededAtKey = "clashbar.config.remote.last_check_succeeded_at.v1"
    let remoteConfigAutoUpdatePoliciesKey = "clashbar.config.remote.auto_update_policies.v1"
    let remoteConfigAutoUpdateLastAttemptAtKey = "clashbar.config.remote.auto_update.last_attempt_at.v1"
    let lastSuccessfulConfigPathKey = "clashbar.last.success.config.path"
    let editableSettingsSnapshotKey = "clashbar.settings.editable.snapshot.v1"
    let systemProxyEnabledOnQuitKey = "clashbar.system_proxy.enabled_on_quit"
    let uiLanguageKey = "clashbar.ui.language"
    let appearanceModeKey = "clashbar.ui.appearance.mode"
    let maxLogEntries = 200
    let hiddenPanelMaxInMemoryLogEntries = 20
    let maxBufferedMihomoLogEntries = 40
    let historyMaxPoints = 60
    let mihomoLogFlushIntervalNanoseconds: UInt64 = 150_000_000
    let foregroundMediumFrequencyIntervalNanoseconds: UInt64 = 4_000_000_000
    let backgroundMediumFrequencyIntervalNanoseconds: UInt64 = 12_000_000_000
    let foregroundLowFrequencyPrimaryTabsIntervalNanoseconds: UInt64 = 20_000_000_000
    let foregroundLowFrequencyOtherTabsIntervalNanoseconds: UInt64 = 45_000_000_000
    let backgroundLowFrequencyIntervalNanoseconds: UInt64 = 120_000_000_000
    let coreMemoryControlRestartCooldown: TimeInterval = 600
    let remoteConfigAutoUpdateScanIntervalNanoseconds: UInt64 = 60_000_000_000
    let trafficPublishIntervalNanoseconds: UInt64 = 500_000_000
    let streamDisconnectLogThrottleInterval: TimeInterval = 2
    let streamReconnectBaseDelayNanoseconds: UInt64 = 1_000_000_000
    let streamReconnectMaxDelayNanoseconds: UInt64 = 8_000_000_000
    // DRY: shared defaults for latency/provider healthcheck endpoints.
    let defaultHealthcheckURL = "https://www.gstatic.com/generate_204"
    let defaultHealthcheckTimeoutMilliseconds = 5000
    var mediumFrequencyIntervalNanoseconds: UInt64 = 4_000_000_000
    var lowFrequencyIntervalNanoseconds: UInt64 = 20_000_000_000
    var currentConnectionsStreamIntervalMilliseconds: Int?
    var currentLogsStreamLevel: String?
    var didAttemptAutoStart = false
    var didCheckSystemProxyConsistencyOnLaunch = false
    var lastCoreFailureAlertKey: String?
    var lastCoreFailureAlertAt: Date?
    var lastCoreMemoryControlRestartAttemptAt: Date?
    let coreFailureAlertThrottleInterval: TimeInterval = 20
    var networkReachabilityStatus: NetworkReachabilityStatus = .unknown
    var shouldResumeCoreAfterNetworkRecovery = false
    var isNetworkReachabilityMonitoring = false
    var pendingCoreFeatureRecoveryState: CoreFeatureRecoveryState?
    var deferredEditableSettingsOverlay: (snapshot: EditableSettingsSnapshot, syncingKey: String)?
    var remoteConfigSources: [String: String] = [:]
    var remoteConfigLastCheckSucceededAt: [String: TimeInterval] = [:]
    var remoteConfigAutoUpdateLastAttemptAt: [String: TimeInterval] = [:]
    var remoteConfigUpdateFeedbackClearTasks: [String: Task<Void, Never>] = [:]
    var remoteConfigAutoUpdateTask: Task<Void, Never>?
    var externalControllerWarningKeys: Set<String> = []
    let streamJSONDecoder = JSONDecoder()
    let initialNoCoreSetupGuideShownKey = "clashbar.core.install.guide.shown.v1"
    let bundlesMihomoCore: Bool
    var didPresentInitialNoCoreSetupGuide = false

    init(
        processManager: (any MihomoControlling)? = nil,
        configManager: ConfigDirectoryManager? = nil,
        workingDirectoryManager: WorkingDirectoryManager = WorkingDirectoryManager(),
        systemProxyService: SystemProxyService = SystemProxyService(),
        tunPermissionService: TunPermissionService = TunPermissionService(),
        configImportService: ConfigImportService = ConfigImportService(),
        appLaunchService: AppLaunchService = AppLaunchService(),
        networkReachabilityMonitor: NetworkReachabilityMonitor = NetworkReachabilityMonitor(),
        clipboardRepository: any ClipboardRepository = PasteboardClipboardRepository(),
        remoteMachineStore: RemoteMachineStore = RemoteMachineStore(),
        streamClock: any StreamClock = SystemStreamClock(),
        streamJitterSource: any StreamJitterSource = SystemStreamJitterSource(),
        startBackgroundRefresh: Bool = true)
    {
        self.processManager = processManager ?? MihomoProcessManager(workingDirectoryManager: workingDirectoryManager)
        self.coreRepository = DefaultCoreRepository(processManager: self.processManager)
        self.workingDirectoryManager = workingDirectoryManager
        self.systemProxyRepository = DefaultSystemProxyRepository(service: systemProxyService)
        self.tunPermissionRepository = DefaultTunPermissionRepository(service: tunPermissionService)
        self.launchAtLoginRepository = DefaultLaunchAtLoginRepository(service: appLaunchService)
        self.networkReachabilityMonitor = networkReachabilityMonitor
        self.clipboardRepository = clipboardRepository
        self.remoteMachineStore = remoteMachineStore
        self.streamClock = streamClock
        self.streamJitterSource = streamJitterSource
        let resolvedConfigManager = configManager ?? ConfigDirectoryManager(
            workingDirectoryManager: workingDirectoryManager)
        self.configRepository = DefaultConfigRepository(
            configManager: resolvedConfigManager,
            configImportService: configImportService)
        self.bundlesMihomoCore = Self.resolveBundledMihomoCoreFlag()
        self.uiLanguage = loadPersistedUILanguage()
        self.appearanceMode = loadPersistedAppearanceMode()
        applyAppAppearance()
        refreshLaunchAtLoginStatus()

        self.mihomoBinaryPath = self.coreRepository.detectedBinaryPath ?? "-"
        if let managedProcess = self.processManager as? MihomoProcessManager {
            let processLogCoalescer = ProcessLogCoalescer()
            managedProcess.onLog = { [weak self] line in
                processLogCoalescer.enqueue(line) { [weak self] lines in
                    guard let self, self.isRemoteTarget != true else { return }
                    for line in lines {
                        self.appendMihomoLog(level: "info", message: line)
                    }
                }
            }
            managedProcess.onTermination = { [weak self] code in
                Task { @MainActor in
                    guard self?.isRemoteTarget != true else { return }
                    let message = self?.tr("log.process.terminated", code) ?? ""
                    self?.statusText = "Failed"
                    self?.apiStatus = .failed
                    self?.resetTrafficPresentation()
                    self?.appendLog(level: "error", message: message)
                    self?.cancelPolling()
                    if self?.coreActionState == .idle, let self, !message.isEmpty {
                        self.presentCoreFailureAlert(
                            title: self.tr("app.core.alert.process_terminated.title"),
                            message: message,
                            dedupeKey: "core-process-terminated",
                            style: .critical)
                    }
                }
            }
        }
        do {
            try self.workingDirectoryManager.bootstrapDirectories()
            seedBundledConfigIfNeeded()
        } catch {
            appendLog(level: "error", message: tr("log.working_dir_init_failed", error.localizedDescription))
        }
        restoreSavedConfigDirectory()
        restoreLastSuccessfulConfigIfAvailable()
        self.remoteConfigSources = loadPersistedRemoteConfigSources()
        self.remoteConfigLastCheckSucceededAt = loadPersistedRemoteConfigLastCheckSucceededAt()
        self.remoteConfigAutoUpdatePolicyByName = loadPersistedRemoteConfigAutoUpdatePolicies()
        self.remoteConfigAutoUpdateLastAttemptAt = loadPersistedRemoteConfigAutoUpdateLastAttemptAt()
        pruneRemoteConfigSourcesIfNeeded()
        pruneRemoteConfigLastCheckSucceededAtIfNeeded()
        pruneRemoteConfigAutoUpdatePoliciesIfNeeded()
        pruneRemoteConfigAutoUpdateLastAttemptAtIfNeeded()
        // Always start in local mode. Remote target is session-level only.
        self.remoteMachineStore.resetActiveTarget()
        self.controllerUIURL = makeControllerUIURL(self.controller)
        if let persisted = loadPersistedEditableSettingsSnapshot() {
            applyEditableSettingsSnapshotToUI(persisted)
            self.preserveLocalSettingsOnNextSync = true
            self.pendingAppLaunchOverlaySettings = persisted
        }

        if startBackgroundRefresh {
            Task {
                await refreshFromAPI(includeSlowCalls: true)
                await applyPendingAppLaunchSettingsOverlayIfNeeded()
                // Register and ping the helper once so launchd can demand-launch it early.
                await self.systemProxyRepository.warmUpHelperIfPossible()
                await self.refreshSystemProxyHelperStatus()
                await refreshSystemProxyStatus()
                await ensureSystemProxyConsistencyOnFirstLaunchIfNeeded()
            }

            self.startRemoteConfigAutoUpdateTaskIfNeeded()

            self.startConfigDirectoryMonitoringIfNeeded()
        }
        if startBackgroundRefresh, self.autoStartCore {
            if !self.shouldDeferAutoStartForMissingManagedCore() {
                Task { [weak self] in
                    await self?.attemptAutoStartIfNeeded()
                }
            }
        }

        self.updateNetworkReachabilityMonitoringState()
        self.refreshMenuBarDisplaySnapshotIfNeeded()
    }

    deinit {
        networkAutoStopTask?.cancel()
        networkAutoStartTask?.cancel()
        deferredEditableSettingsOverlayTask?.cancel()
        configDirectoryMonitorTask?.cancel()
        trafficDecodeTask?.cancel()
        trafficLoopObservationTask?.cancel()
        trafficLoopRecoveryTask?.cancel()
        mihomoLogFlushTask?.cancel()
        mediumFrequencyTask?.cancel()
        lowFrequencyTask?.cancel()
        for task in streamReceiveTasks.values {
            task.cancel()
        }
        for task in streamReconnectTasks.values {
            task.cancel()
        }
        for webSocketTask in streamWebSocketTasks.values {
            webSocketTask.cancel(with: .goingAway, reason: nil)
        }
        providerRefreshTask?.cancel()
        remoteConfigAutoUpdateTask?.cancel()
        for task in remoteConfigUpdateFeedbackClearTasks.values {
            task.cancel()
        }
        remoteConfigUpdateFeedbackClearTasks.removeAll()
    }

    private static func resolveBundledMihomoCoreFlag() -> Bool {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "ClashBarBundlesMihomoCore") else {
            return true
        }

        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            return NSString(string: string).boolValue
        }
        return true
    }
}
