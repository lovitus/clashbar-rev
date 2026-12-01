import Foundation

@MainActor
extension AppSession {
    private func systemProxyInlineIssue(for error: Error) -> SystemProxyInlineIssue {
        if let serviceError = error as? SystemProxyServiceError {
            switch serviceError {
            case .invalidPort:
                return .portNotConfigured
            default:
                break
            }
        }
        return .portReadFailed
    }

    private func proxyRuntimeConfigRepository(using transport: any MihomoAPITransporting) -> RuntimeConfigRepository {
        DefaultRuntimeConfigRepository(transport: transport)
    }

    private func proxyRepository(using transport: any MihomoAPITransporting) -> ProxyRepository {
        DefaultProxyRepository(transport: transport)
    }

    private func switchCoreModeUseCase() throws -> SwitchCoreModeUseCase {
        try SwitchCoreModeUseCase(repository: self.proxyRuntimeConfigRepository(using: self.modeSwitchTransport()))
    }

    private func patchRuntimeConfigUseCase() throws -> PatchRuntimeConfigUseCase {
        try PatchRuntimeConfigUseCase(repository: self.proxyRuntimeConfigRepository(using: self.clientOrThrow()))
    }

    private func switchProxyNodeUseCase() throws -> SwitchProxyNodeUseCase {
        try SwitchProxyNodeUseCase(repository: self.proxyRepository(using: self.clientOrThrow()))
    }

    func switchMode(to target: CoreMode) async {
        if !isModeSwitchEnabled || modeSwitchInFlight || target == currentMode { return }
        modeSwitchInFlight = true
        defer { modeSwitchInFlight = false }

        // Optimistic UI update: keep interaction snappy, polling will reconcile if server differs.
        currentMode = target

        do {
            try await self.switchCoreModeUseCase().execute(mode: target)
        } catch {
            // Intentional no-op: mode switch failures stay silent by product decision.
        }
    }

    func toggleSystemProxy(_ enabled: Bool) async {
        isProxySyncing = true
        defer { isProxySyncing = false }

        // Never auto-repair from toggle path. Toggle only applies state when helper is already healthy.
        await self.refreshSystemProxyHelperStatus()
        if enabled, self.systemProxyHelperState != .running {
            self.systemProxyInlineIssue = nil
            let reason = self.systemProxyHelperFailureMessage ?? tr("ui.common.unknown")
            appendLog(level: "error", message: tr("log.system_proxy.toggle_failed", reason))
            return
        }

        do {
            if enabled {
                let target: (host: String, ports: SystemProxyPorts)
                do {
                    target = try await resolveSystemProxyTargetFromRuntimeConfig()
                } catch {
                    self.systemProxyInlineIssue = self.systemProxyInlineIssue(for: error)
                    systemProxyActiveDisplay = nil
                    throw error
                }

                self.systemProxyInlineIssue = nil
                try await applySystemProxy(enabled: true, host: target.host, ports: target.ports)
                systemProxyActiveDisplay = self.buildSystemProxyDisplayString(host: target.host, ports: target.ports)
            } else {
                try await applySystemProxy(enabled: false, host: self.controllerHost(), ports: .disabled)
                self.systemProxyInlineIssue = nil
                systemProxyActiveDisplay = nil
            }

            // Keep a core-side sync call so proxy toggle and runtime config stay aligned.
            try await self.patchRuntimeConfigUseCase().execute(body: ["mode": .string(currentMode.rawValue)])

            isSystemProxyEnabled = enabled
            if self.systemProxyHelperState == .unknown
                || self.systemProxyHelperState == .running
            {
                self.systemProxyHelperState = .running
                self.systemProxyHelperIssue = .none
                self.systemProxyHelperFailureMessage = nil
            }
            let state = enabled ? tr("log.system_proxy.enabled") : tr("log.system_proxy.disabled")
            appendLog(level: "info", message: tr("log.system_proxy.toggled", state))
        } catch {
            appendLog(level: "error", message: tr("log.system_proxy.toggle_failed", systemProxyErrorMessage(error)))
            await self.refreshSystemProxyHelperStatus()
            await refreshSystemProxyStatus()
        }
    }

    func copyProxyCommand() {
        self.copyLocalProxyCommand()
    }

    func copyLocalProxyCommand() {
        self.copyProxyCommand(host: "127.0.0.1")
    }

    func copyManagedEndpointProxyCommand() {
        self.copyProxyCommand(host: self.controllerHost())
    }

    func localProxyCommandTargetDisplay() -> String {
        let ports = currentSystemProxyPortsFromState()
        return self.buildSystemProxyDisplayString(host: "127.0.0.1", ports: ports) ?? "127.0.0.1"
    }

    func managedEndpointProxyCommandTargetDisplay() -> String {
        let ports = currentSystemProxyPortsFromState()
        return self.buildSystemProxyDisplayString(host: self.controllerHost(), ports: ports) ?? self.controllerHost()
    }

    private func copyProxyCommand(host: String) {
        let ports = currentSystemProxyPortsFromState()
        let httpPort = ports.httpPort ?? ports.socksPort ?? effectiveMixedPort()
        let socksPort = ports.socksPort ?? ports.httpPort ?? httpPort
        let script = BuildTerminalProxyCommandUseCase().execute(host: host, httpPort: httpPort, socksPort: socksPort)
        copyTextToPasteboard(script)
        appendLog(level: "info", message: tr("log.proxy_export.copied"))
    }

    func switchProxy(group: String, target: String) async {
        await runNoResponseAction(tr("log.action_name.switch_proxy", group, target)) {
            try await self.switchProxyNodeUseCase().execute(group: group, target: target)
            await self.refreshProxyGroups()
        }
    }

    func refreshGroupLatency(_ group: ProxyGroup) async {
        let generation = self.proxyPresentationGeneration
        if await self.measureGroupLatency(group, generation: generation),
           generation == self.proxyPresentationGeneration
        {
            await self.refreshProxyGroups()
        }
    }

    private func measureGroupLatency(_ group: ProxyGroup, generation: Int) async -> Bool {
        guard generation == self.proxyPresentationGeneration,
              self.groupLatencyLoading.insert(group.name).inserted else { return false }
        defer {
            if generation == self.proxyPresentationGeneration { self.groupLatencyLoading.remove(group.name) }
        }
        do {
            let client = try self.clientOrThrow()
            let useCase = MeasureGroupLatencyUseCase(repository: self.proxyRepository(using: client))
            let response = try await useCase.execute(
                group: group.name, url: group.testUrl ?? self.defaultHealthcheckURL,
                timeout: group.timeout ?? self.defaultHealthcheckTimeoutMilliseconds)
            guard generation == self.proxyPresentationGeneration, client === self.apiClient else { return false }
            self.groupLatencies[group.name] = response.values.filter { $0.value > 0 }
            return true
        } catch {
            if generation == self.proxyPresentationGeneration {
                self.appendLog(
                    level: "error",
                    message: self.tr("log.action.failed", group.name, error.localizedDescription))
            }
            return false
        }
    }

    func refreshAllGroupLatencies(includeHiddenGroups: Bool = false) async {
        let generation = self.proxyPresentationGeneration
        let groups = includeHiddenGroups
            ? proxyGroups
            : proxyGroups.filter { $0.hidden != true }
        let measured = await withTaskGroup(of: Bool.self) { taskGroup in
            for group in groups {
                taskGroup.addTask { [weak self] in
                    await self?.measureGroupLatency(group, generation: generation) ?? false
                }
            }
            var anySucceeded = false
            for await result in taskGroup where result {
                anySucceeded = true
            }
            return anySucceeded
        }
        if measured, generation == self.proxyPresentationGeneration {
            await self.refreshProxyGroups()
        }
    }

    func refreshNodeLatency(group: ProxyGroup, node: String) async {
        let key = ProxyLatencyTestKey(group: group.name, node: node)
        guard self.proxyLatencyTesting.insert(key).inserted else { return }
        let generation = self.proxyPresentationGeneration
        defer {
            if generation == self.proxyPresentationGeneration { self.proxyLatencyTesting.remove(key) }
        }
        do {
            let client = try self.clientOrThrow()
            let delay = try await self.proxyRepository(using: client).measureNodeLatency(
                node: node, url: group.testUrl ?? self.defaultHealthcheckURL,
                timeout: group.timeout ?? self.defaultHealthcheckTimeoutMilliseconds)
            guard generation == self.proxyPresentationGeneration, client === self.apiClient else { return }
            self.groupLatencies[group.name, default: [:]][node] = delay
        } catch {
            guard generation == self.proxyPresentationGeneration else { return }
            if case let APIError.statusCode(code, _) = error, code == 503 || code == 504 {
                self.groupLatencies[group.name, default: [:]][node] = 0
            }
            self.appendLog(level: "error", message: self.tr("log.action.failed", node, error.localizedDescription))
        }
    }

    func delayText(group: String, node: String, fallbackToGroupHistory: Bool = false) -> String {
        guard let value = delayValue(
            group: group,
            node: node,
            fallbackToGroupHistory: fallbackToGroupHistory)
        else { return tr("ui.common.unknown") }
        if value == 0 { return tr("ui.proxy.latency_failed") }
        return tr("ui.common.latency_ms", value)
    }

    func delayValue(group: String, node: String, fallbackToGroupHistory: Bool = false) -> Int? {
        if let liveValue = groupLatencies[group]?[node] {
            return liveValue
        }
        if let historyValue = proxyHistoryLatestDelay[node] {
            return historyValue
        }
        if fallbackToGroupHistory {
            return proxyHistoryLatestDelay[group]
        }
        return nil
    }

    func controllerHost() -> String {
        guard let host = controllerHost(from: controller), !host.isEmpty else {
            return "127.0.0.1"
        }
        return host
    }

    func buildSystemProxyDisplayString(host: String, ports: SystemProxyPorts) -> String? {
        guard let port = ports.primaryPort, port > 0 else { return nil }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedHost.contains(":"), !trimmedHost.hasPrefix("[") {
            return "[\(trimmedHost)]:\(port)"
        }
        return "\(trimmedHost):\(port)"
    }

    func makeControllerUIURL(_ controller: String) -> String {
        "\(normalizedControllerAddress(controller))/ui"
    }
}
