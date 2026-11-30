import Foundation

@MainActor
extension AppSession {
    func startConfigDirectoryMonitoringIfNeeded() {
        guard self.configDirectoryWatch == nil, let directory = self.ensureConfigDirectoryAvailable() else { return }
        self.observeConfigDirectory(directory)
        _ = self.configRepository.reloadConfigs()
        self.acknowledgeSelectedConfigChange()
    }

    func stopConfigDirectoryMonitoring() {
        self.configDirectoryMonitorTask?.cancel()
        self.configDirectoryMonitorTask = nil
        self.configDirectoryWatch = nil
        self.selectedConfigWatch = nil
        self.selectedConfigMonitorSignature = nil
        self.pendingConfigChangeRestart = false
    }

    func scheduleConfigDirectoryCheck() {
        guard self.configDirectoryWatch != nil, !self.isRemoteTarget else { return }
        self.configDirectoryMonitorTask?.cancel()
        self.configDirectoryMonitorTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self else { return }
            self.configDirectoryMonitorTask = nil
            await self.handleConfigDirectoryChangesIfNeeded()
        }
    }

    private func observeConfigDirectory(_ directory: URL) {
        // If the directory itself is being replaced, its parent observes its reappearance.
        let url = FileManager.default.fileExists(atPath: directory.path) ? directory : directory
            .deletingLastPathComponent()
        if self.configDirectoryWatch?.stillObserves(url) != true {
            self.configDirectoryWatch = self.makeConfigWatch(url)
        }
    }

    private func makeConfigWatch(_ url: URL) -> ConfigFileWatch? {
        ConfigFileWatch(url: url) { [weak self] in self?.scheduleConfigDirectoryCheck() }
    }

    func acknowledgeSelectedConfigChange() {
        if let url = self.configRepository.selectedConfig, self.configDirectoryWatch != nil {
            if self.selectedConfigWatch?.stillObserves(url) != true {
                self.selectedConfigWatch = self.makeConfigWatch(url)
            }
        } else {
            self.selectedConfigWatch = nil
        }
        self.selectedConfigMonitorSignature = self.currentSelectedConfigMonitorSignature()
    }

    private func handleConfigDirectoryChangesIfNeeded() async {
        guard !self.isRemoteTarget, let directory = self.configRepository.configDirectory else { return }
        self.observeConfigDirectory(directory)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let previousSelectedSignature = self.selectedConfigMonitorSignature
        _ = self.configRepository.reloadConfigs()
        self.syncSelectedConfigStateForMonitoring()
        self.syncConfigDisplayState()
        self.acknowledgeSelectedConfigChange()

        guard self.pendingConfigChangeRestart || previousSelectedSignature != self.selectedConfigMonitorSignature
        else { return }
        guard self.isRuntimeRunning else {
            self.pendingConfigChangeRestart = false
            return
        }

        if self.isCoreActionProcessing {
            // Skip restart chaining for in-flight TUN operations; those already include a controlled restart.
            if !self.isTunSyncing {
                self.pendingConfigChangeRestart = true
            }
            return
        }

        self.pendingConfigChangeRestart = false
        self.appendLog(level: "info", message: self.tr("log.config.changed_restart"))
        await self.restartCore(trigger: .configSwitch)
    }

    func currentSelectedConfigMonitorSignature() -> String? {
        guard let selected = self.configRepository.selectedConfig else { return nil }
        var info = stat()
        guard stat(selected.path, &info) == 0 else { return nil }
        return "\(selected.path):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }

    @discardableResult
    private func syncSelectedConfigStateForMonitoring() -> String? {
        guard let selected = self.configRepository.selectedConfig else {
            self.selectedConfigName = "-"
            self.defaults.removeObject(forKey: self.selectedConfigKey)
            return nil
        }

        self.selectedConfigName = selected.lastPathComponent
        self.defaults.set(selected.lastPathComponent, forKey: self.selectedConfigKey)
        return selected.path
    }
}
