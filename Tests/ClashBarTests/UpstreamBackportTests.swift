import AppKit
import XCTest
@testable import ClashBar

@MainActor
private final class ValidationClipboard: ClipboardRepository {
    var contents: String?
    func copy(_ text: String) {
        self.contents = text
    }
}

final class UpstreamBackportTests: XCTestCase {
    @MainActor
    func testConnectionPreferencesSurviveReopening() {
        let keys = ["clashbar.connections.transportFilter", "clashbar.connections.sortOption"]
        let defaults = UserDefaults.standard
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) {
            defaults.set(value, forKey: key)
        } }
        for key in keys {
            defaults.set("obsolete", forKey: key)
        }
        let first = ConnectionsTabViewModel()
        XCTAssertEqual(first.transportFilter, .all)
        XCTAssertEqual(first.sortOption, .default)
        first.transportFilter = .udp
        first.sortOption = .totalDesc
        first.filterText = "example"
        let reopened = ConnectionsTabViewModel()
        XCTAssertEqual(reopened.transportFilter, .udp)
        XCTAssertEqual(reopened.sortOption, .totalDesc)
        XCTAssertEqual(reopened.filterText, "")
    }

    @MainActor
    func testConfigDiscoveryAndFileReplacement() async throws {
        let directories = try self.temporaryDirectories()
        defer { try? FileManager.default.removeItem(at: directories.homeDirectory) }
        let session = AppSession(workingDirectoryManager: directories, startBackgroundRefresh: false)
        session.stopNetworkReachabilityMonitoring(resetState: true)
        session.startConfigDirectoryMonitoringIfNeeded()
        defer { session.stopConfigDirectoryMonitoring() }
        let file = directories.configDirectoryURL.appendingPathComponent("edited.yaml")
        try Data("mode: rule\n".utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertTrue(session.availableConfigFileNames.contains(file.lastPathComponent))
        await session.selectConfigFile(named: file.lastPathComponent)
        XCTAssertEqual(session.selectedConfigName, file.lastPathComponent)
        try Data("mode: global\n".utf8).write(to: file, options: .atomic)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(session.selectedConfigMonitorSignature, session.currentSelectedConfigMonitorSignature())
        let previous = session.selectedConfigMonitorSignature
        let writer = try FileHandle(forWritingTo: file)
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("# edited again\n".utf8))
        try writer.close()
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertNotEqual(session.selectedConfigMonitorSignature, previous)
        XCTAssertEqual(session.selectedConfigMonitorSignature, session.currentSelectedConfigMonitorSignature())
    }

    @MainActor
    func testLogFloodWhileMainThreadIsBusy() async throws {
        let directories = try self.temporaryDirectories()
        defer { try? FileManager.default.removeItem(at: directories.homeDirectory) }
        let process = MihomoProcessManager(workingDirectoryManager: directories)
        let session = AppSession(
            processManager: process,
            workingDirectoryManager: directories,
            startBackgroundRefresh: false)
        session.stopNetworkReachabilityMonitoring(resetState: true)
        session.isPanelPresented = true
        self.emitFlood(process)
        try await Task.sleep(for: .milliseconds(650))
        let logs = session.errorLogs.filter { $0.source == .mihomo }.map(\.message)
        let repeats = logs.filter { $0 == "repeated output" }
        XCTAssertEqual(repeats.count, 1)
        XCTAssertTrue(logs.contains("last distinct output"))
        XCTAssertTrue(logs.contains { $0.contains("119") })
        for index in 0..<240 { session.appendLog(level: "info", message: "entry \(index)") }
        XCTAssertEqual(session.errorLogs.count, 200)
        session.setPanelVisibility(false)
        XCTAssertEqual(session.errorLogs.count, 20)
        session.appendLog(level: "warning", message: "probe secret=fixture-only")
        XCTAssertEqual(session.errorLogs.first?.message, "probe secret=***")
        session.clearAllLogs()
        XCTAssertTrue(session.errorLogs.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directories.logsDirectoryURL.path), [])
    }

    private func emitFlood(_ process: MihomoProcessManager) {
        for _ in 0..<4 {
            for _ in 0..<30 {
                process.onLog?("repeated output")
            }
            Thread.sleep(forTimeInterval: 0.19)
        }
        process.onLog?("last distinct output")
    }

    @MainActor
    func testProfileDefaultPreservesExplicitYamlStacks() async throws {
        let directories = try self.temporaryDirectories()
        defer { try? FileManager.default.removeItem(at: directories.homeDirectory) }
        let session = AppSession(workingDirectoryManager: directories, startBackgroundRefresh: false)
        session.stopNetworkReachabilityMonitoring(resetState: true)
        let key = "clashbar.tun.stack"
        let previous = session.defaults.object(forKey: key)
        defer { session.defaults.set(previous, forKey: key) }
        session.defaults.removeObject(forKey: key)
        let url = directories.configDirectoryURL.appendingPathComponent("stack-shapes.yaml")
        let profiles: [(String, TunStack?)] = [
            ("mode: rule\n", .mixed), ("tun:\n  enable: false\n", .mixed),
            ("tun:\n  stack: system\n", nil), ("tun: {enable: false, stack: system}\n", nil),
            ("  tun:\n    stack: gvisor\n", nil), ("'tun':\n  'stack': system\n", nil),
            ("base: &t {stack: system}\ntun:\n  <<: *t\n", nil),
            (#"{"tun":{"stack":"system"}}"#, nil), (#"{"tun":{"enable":false}}"#, .mixed),
        ]
        let client = try session.clientOrThrow()
        for (profile, expected) in profiles {
            try Data(profile.utf8).write(to: url, options: .atomic)
            if session.selectedConfigName != url.lastPathComponent {
                session.reloadConfigFileList()
                await session.selectConfigFile(named: url.lastPathComponent)
            }
            let stack = await session.preferredTunStackForEnable(using: client)
            XCTAssertEqual(stack, expected, "Explicit profile syntax must survive the override decision: \(profile)")
        }
    }

    @MainActor
    func testValidationAlertCopiesAllScrollableDetails() throws {
        let directories = try self.temporaryDirectories()
        defer { try? FileManager.default.removeItem(at: directories.homeDirectory) }
        let clipboard = ValidationClipboard()
        let session = AppSession(
            workingDirectoryManager: directories,
            clipboardRepository: clipboard,
            startBackgroundRefresh: false)
        session.stopNetworkReachabilityMonitoring(resetState: true)
        let details = (1...90).map { "Validation detail \($0)" }.joined(separator: "\n")
        let timer = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let content = NSApp.modalWindow?.contentView else {
                    XCTFail("Expected a modal validation alert")
                    NSApp.abortModal()
                    return
                }
                @MainActor func descendants(_ view: NSView) -> [NSView] {
                    [view] + view.subviews.flatMap { descendants($0) }
                }
                let views = descendants(content)
                let documents = views.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }
                XCTAssertTrue(documents.contains { $0.string == details && $0.isSelectable })
                guard let button = views.compactMap({ $0 as? NSButton })
                    .first(where: { $0.title == session.tr("ui.action.copy_details") })
                else {
                    XCTFail("Expected a Copy Details button")
                    NSApp.abortModal()
                    return
                }
                button.performClick(nil)
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        session.handleConfigValidationFailure(configPath: "invalid.yaml", details: details)
        timer.invalidate()
        XCTAssertEqual(clipboard.contents, details)
    }

    private func temporaryDirectories() throws -> WorkingDirectoryManager {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = WorkingDirectoryManager(homeDirectory: directory)
        try manager.bootstrapDirectories()
        return manager
    }
}
