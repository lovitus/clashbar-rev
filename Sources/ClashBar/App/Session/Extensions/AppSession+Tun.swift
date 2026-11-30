import Foundation

enum TunModeError: LocalizedError {
    case runtimeStateMismatch(expected: Bool)
    case stackMismatch
    case unsupportedMips

    var errorDescription: String? {
        switch self {
        case let .runtimeStateMismatch(expected):
            "TUN runtime state mismatch. expected=\(expected)"
        case .stackMismatch: "Unexpected TUN stack or enable state"
        case .unsupportedMips: "mips requires mihomo v1.19.31 or later"
        }
    }
}

@MainActor
extension AppSession {
    private var validateTunPermissionsUseCase: ValidateTunPermissionsUseCase {
        ValidateTunPermissionsUseCase(repository: self.tunPermissionRepository)
    }

    private var grantTunPermissionsUseCase: GrantTunPermissionsUseCase {
        GrantTunPermissionsUseCase(repository: self.tunPermissionRepository)
    }

    func toggleTunMode(_ enabled: Bool) async {
        guard !isTunSyncing else { return }
        guard enabled != isTunEnabled else { return }

        guard let client = try? self.clientOrThrow() else { return }
        isTunSyncing = true
        defer { isTunSyncing = false }

        do {
            if enabled, !self.isRemoteTarget {
                try await self.ensureTunPermissions(requestIfMissing: true)
            }

            guard self.isRemoteTarget || self.isRuntimeRunning else { return }
            guard self.apiClient === client else { return }
            try await self.patchTunConfig(enable: enabled)

            guard self.apiClient === client else { return }
            let config = try await fetchRuntimeConfigSnapshot()
            let actualState = config.tunEnabled ?? false
            isTunEnabled = actualState
            persistEditableSettingsSnapshot()

            if actualState == enabled {
                appendLog(
                    level: "info",
                    message: tr("log.tun.toggled", enabled ? tr("log.tun.enabled") : tr("log.tun.disabled")))
            } else {
                appendLog(
                    level: "error",
                    message: tr("log.tun.toggle_failed", tr("app.tun.error.runtime_state_mismatch")))
            }
        } catch {
            guard self.apiClient === client else { return }
            appendLog(level: "error", message: tr("log.tun.toggle_failed", self.tunErrorMessage(error)))
            await self.refreshTunStatusFromRuntimeConfig()
        }
    }

    func selectTunStack(_ stack: TunStack) async {
        guard self.isTunToggleEnabled, let client = try? self.clientOrThrow() else { return }
        self.isTunSyncing = true
        self.settingsErrorMessage = nil
        defer { self.isTunSyncing = false }
        do {
            if stack == .mips {
                let version: VersionInfo = try await client.request(.version)
                guard TunStack.supportsMips(version: version.version) else { throw TunModeError.unsupportedMips }
            }
            guard self.apiClient === client else { return }
            let before: ConfigSnapshot = try await client.request(.getConfigs)
            guard self.apiClient === client else { return }
            guard let enabled = before.tunEnabled else { throw TunModeError.stackMismatch }
            if before.tun?.stack?.lowercased() != stack.rawValue {
                try await self.writeTunStack(stack, enabled: enabled, using: client)
            }
            guard self.apiClient === client else { return }
            let after = try await self.fetchRuntimeConfigSnapshot()
            guard self.apiClient === client else { return }
            guard after.tunEnabled == enabled, self.runtimeTunStack == stack else {
                // mihomo can acknowledge a failed TUN rebind with HTTP 204 and leave the listener down.
                if enabled, after.tunEnabled == false, self.runtimeTunStack == stack,
                   let old = before.tun?.stack.flatMap({ TunStack(rawValue: $0.lowercased()) }), old != stack
                {
                    try await self.writeTunStack(old, enabled: true, using: client)
                    guard self.apiClient === client else { return }
                    _ = try await self.fetchRuntimeConfigSnapshot()
                }
                throw TunModeError.stackMismatch
            }
            if !self.isRemoteTarget {
                self.defaults.set(stack.rawValue, forKey: Self.tunStackKey)
            }
        } catch {
            guard self.apiClient === client else { return }
            let message = self.tunErrorMessage(error)
            self.settingsErrorMessage = message
            self.appendLog(level: "error", message: message)
            await self.refreshTunStatusFromRuntimeConfig()
        }
    }

    private func writeTunStack(_ stack: TunStack, enabled: Bool, using client: MihomoAPIClient) async throws {
        try await client.requestNoResponse(.patchConfigs(body: [
            "tun": .object(["enable": .bool(enabled), "stack": .string(stack.rawValue)]),
        ]))
    }

    private static let tunStackKey = "clashbar.tun.stack"

    func preferredTunStackForEnable(using client: MihomoAPIClient) async -> TunStack? {
        guard !self.isRemoteTarget else { return nil }
        if let saved = self.defaults.string(forKey: Self.tunStackKey).flatMap(TunStack.init(rawValue:)) {
            if saved != .mips { return saved }
            let version: VersionInfo? = try? await client.request(.version)
            if let version, TunStack.supportsMips(version: version.version) { return saved }
        }
        return self.selectedConfigDeclaresTunStack() ? nil : .mixed
    }

    func prepareTunOverlayForCoreStartup(_ overlay: EditableSettingsSnapshot) async throws -> EditableSettingsSnapshot {
        guard overlay.tunEnabled else { return overlay }

        do {
            // On app updates, bundled mihomo may lose setuid/root ownership.
            // Request permission proactively to avoid silently disabling TUN on startup.
            try await self.ensureTunPermissions(requestIfMissing: true)
            return overlay
        } catch {
            isTunEnabled = false
            persistEditableSettingsSnapshot()
            appendLog(level: "warning", message: tr("log.tun.startup_disabled"))
            return overlay.withTunEnabled(false)
        }
    }

    func validateTunPermissionsOnStartup() async {
        guard isTunEnabled else { return }
        do {
            try await self.ensureTunPermissions(requestIfMissing: false)
        } catch {
            if isRuntimeRunning {
                try? await self.patchTunConfig(enable: false)
            }
            isTunEnabled = false
            persistEditableSettingsSnapshot()
            appendLog(level: "warning", message: tr("log.tun.startup_disabled"))
        }
    }

    func tunErrorMessage(_ error: Error) -> String {
        if let permissionError = error as? TunPermissionServiceError {
            switch permissionError {
            case .coreBinaryNotFound, .coreBinaryNotExecutable:
                return tr("app.tun.error.binary_not_found", workingDirectoryManager.coreDirectoryURL.path)
            case .permissionMissing:
                return tr("app.tun.error.permission_missing")
            case .authorizationCancelled:
                return tr("app.tun.error.authorization_cancelled")
            case let .authorizationFailed(message):
                return tr("app.tun.error.authorization_failed", message)
            case .permissionVerificationFailed:
                return tr("app.tun.error.permission_verify_failed")
            }
        }

        if let tunModeError = error as? TunModeError {
            switch tunModeError {
            case .runtimeStateMismatch:
                return tr("app.tun.error.runtime_state_mismatch")
            case .stackMismatch:
                return tr("app.tun.stack_mismatch")
            case .unsupportedMips:
                return tr("app.tun.stack_version")
            }
        }

        if let apiError = error as? APIError,
           case .statusCode = apiError
        {
            return tr("app.tun.error.patch_failed", apiError.localizedDescription)
        }

        return error.localizedDescription
    }

    func resolvedMihomoBinaryPath() -> String? {
        if let detected = coreRepository.detectedBinaryPath,
           !detected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return detected
        }

        let current = mihomoBinaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty || current == "-" {
            return nil
        }
        return current
    }

    func ensureTunPermissions(requestIfMissing: Bool) async throws {
        guard let binaryPath = resolvedMihomoBinaryPath() else {
            throw TunPermissionServiceError.coreBinaryNotFound
        }

        do {
            try self.validateTunPermissionsUseCase.execute(binaryPath: binaryPath)
        } catch TunPermissionServiceError.permissionMissing {
            guard requestIfMissing else {
                throw TunPermissionServiceError.permissionMissing
            }
            appendLog(level: "info", message: tr("log.tun.permission_requesting"))
            try await self.grantTunPermissionsUseCase.execute(binaryPath: binaryPath)
            appendLog(level: "info", message: tr("log.tun.permission_granted"))
        }
    }

    func verifyTunAfterOverlayIfNeeded(overlay: EditableSettingsSnapshot) async {
        guard overlay.tunEnabled, isRuntimeRunning else { return }
        guard pendingCoreFeatureRecoveryState == nil else { return }

        do {
            let config = try await fetchRuntimeConfigSnapshot()
            if config.tunEnabled == true {
                isTunEnabled = true
                persistEditableSettingsSnapshot()
                return
            }

            try await self.patchTunConfig(enable: true)
            try await self.verifyTunRuntimeState(expectedEnabled: true)
            isTunEnabled = true
            persistEditableSettingsSnapshot()
            appendLog(level: "info", message: tr("log.tun.toggled", tr("log.tun.enabled")))
        } catch {
            appendLog(level: "error", message: tr("log.tun.toggle_failed", self.tunErrorMessage(error)))
        }
    }

    func applyTunRuntimeChange(enabled: Bool) async throws {
        guard self.isRemoteTarget || self.isRuntimeRunning else { return }
        try await self.patchTunConfig(enable: enabled)
        try await self.verifyTunRuntimeState(expectedEnabled: enabled)
    }

    func verifyTunRuntimeState(expectedEnabled: Bool) async throws {
        let config = try await fetchRuntimeConfigSnapshot()
        let actual = config.tunEnabled ?? false
        if actual != expectedEnabled {
            throw TunModeError.runtimeStateMismatch(expected: expectedEnabled)
        }
    }

    func patchTunConfig(enable: Bool) async throws {
        let client = try clientOrThrow()
        var tunBody: [String: JSONValue] = ["enable": .bool(enable)]

        if enable, let stack = await self.preferredTunStackForEnable(using: client) {
            tunBody["stack"] = .string(stack.rawValue)
        }

        guard self.apiClient === client else { throw CancellationError() }
        var body: [String: JSONValue] = ["tun": .object(tunBody)]
        if enable {
            body["dns"] = .object(["enable": .bool(true)])
        }
        try await self.makePatchRuntimeConfigUseCase(using: client).execute(body: body)
    }

    func ensureTunStackOnStartupIfNeeded() async {
        guard !self.isRemoteTarget, self.isRuntimeRunning else { return }

        do {
            let client = try clientOrThrow()
            let config = try await fetchRuntimeConfigSnapshot()
            guard config.tunEnabled == true else { return }
            let stack = await self.preferredTunStackForEnable(using: client)
            guard self.apiClient === client else { return }

            var body: [String: JSONValue] = [
                "dns": .object(["enable": .bool(true)]),
            ]
            if let stack, config.tun?.stack?.lowercased() != stack.rawValue {
                body["tun"] = .object(["enable": .bool(true), "stack": .string(stack.rawValue)])
            }
            try await self.makePatchRuntimeConfigUseCase(using: client).execute(body: body)
            if body["tun"] != nil, let stack, self.apiClient === client {
                let after = try await self.fetchRuntimeConfigSnapshot()
                guard after.tunEnabled == true, self.runtimeTunStack == stack else { throw TunModeError.stackMismatch }
            }
        } catch {
            appendLog(level: "error", message: tr("log.tun.startup_check_failed", self.tunErrorMessage(error)))
        }
    }

    private func selectedConfigDeclaresTunStack() -> Bool {
        guard
            !self.isRemoteTarget, let configPath = self.configRepository.selectedConfig?.path,
            let raw = try? String(contentsOfFile: configPath, encoding: .utf8)
        else {
            return false
        }

        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let tunRange = self.topLevelBlockRange(for: "tun", lines: lines) else { return false }
        return self.childLineExists(for: "stack", lines: lines, range: tunRange)
    }

    private func childLineExists(for key: String, lines: [String], range: Range<Int>) -> Bool {
        for index in (range.lowerBound + 1)..<range.upperBound {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }

            let leadingSpaces = line.prefix { $0 == " " || $0 == "\t" }.count
            guard leadingSpaces > 0 else { continue }

            let content = String(line.dropFirst(leadingSpaces)).trimmingCharacters(in: .whitespaces)
            if content == "\(key):" || content.hasPrefix("\(key): ") {
                return true
            }
        }
        return false
    }

    private func topLevelBlockRange(for key: String, lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { self.isTopLevelKeyLine($0, key: key) }) else {
            return nil
        }

        var end = lines.count
        if start + 1 < lines.count {
            for index in (start + 1)..<lines.count where self.isTopLevelMappingLine(lines[index]) {
                end = index
                break
            }
        }
        return start..<end
    }

    private func isTopLevelKeyLine(_ line: String, key: String) -> Bool {
        guard line.prefix(while: { $0 == " " || $0 == "\t" }).isEmpty else { return false }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return false }
        return trimmed == "\(key):" || trimmed.hasPrefix("\(key): ")
    }

    private func isTopLevelMappingLine(_ line: String) -> Bool {
        guard line.prefix(while: { $0 == " " || $0 == "\t" }).isEmpty else { return false }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return false }
        return trimmed.contains(":")
    }

    func refreshTunStatusFromRuntimeConfig() async {
        do {
            let config = try await fetchRuntimeConfigSnapshot()
            if let tunEnabled = config.tunEnabled, isTunEnabled != tunEnabled {
                isTunEnabled = tunEnabled
                persistEditableSettingsSnapshot()
            }
        } catch {
            // Keep current UI state when runtime config refresh is unavailable.
        }
    }
}
