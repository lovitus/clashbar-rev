import Combine
import SwiftUI
import XCTest
@testable import ClashBar

final class ControllerBackportTests: XCTestCase {
    @MainActor
    func testActionsAgainstTwoRealControllers() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let current = env["CLASHBAR_TEST_CURRENT"] else {
            throw XCTSkip("Run with Tests/Fixtures/with_mihomo.py and two mihomo binaries")
        }
        let older = try XCTUnwrap(env["CLASHBAR_TEST_OLDER"])
        let http = try XCTUnwrap(env["CLASHBAR_TEST_HTTP"])
        let geoRoot = try URL(fileURLWithPath: XCTUnwrap(env["CLASHBAR_TEST_GEO_ROOT"]))
        let directories = WorkingDirectoryManager(homeDirectory: geoRoot)
        let process = MihomoProcessManager(workingDirectoryManager: directories)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = AppSession(
            processManager: process,
            workingDirectoryManager: directories,
            remoteMachineStore: RemoteMachineStore(defaults: defaults),
            startBackgroundRefresh: false)
        session.stopNetworkReachabilityMonitoring(resetState: true)
        process.onTermination = { code in XCTFail("Fixture core exited unexpectedly with status \(code)") }
        let listening = XCTestExpectation(description: "Managed controller bound its assigned loopback port")
        listening.assertForOverFulfill = false
        let receiveLog = process.onLog
        process.onLog = { line in
            receiveLog?(line)
            if line.contains("RESTful API listening at: \(current)") { listening.fulfill() }
            for marker in ["External controller listen error", "sudo:", "AssertionError", "panic:"] where line.contains(marker) {
                XCTFail("Managed core startup diagnostic: \(marker)")
            }
        }
        await session.selectConfigFile(named: "00-test.yaml")
        let initialProcess = try await process.startAsync(
            configPath: directories.configDirectoryURL.appendingPathComponent("00-test.yaml").path,
            controller: current)
        defer {
            session.stopConfigDirectoryMonitoring()
            session.cancelPolling()
            process.stop()
        }
        session.controller = current
        session.controllerSecret = env["CLASHBAR_TEST_LOCAL_SECRET"]
        session.ensureAPIClient()
        let local = try session.clientOrThrow()
        let readyResult = await XCTWaiter.fulfillment(of: [listening], timeout: 15)
        guard readyResult == .completed else {
            XCTFail("Managed core did not announce the authenticated loopback listener")
            return
        }
        let _: VersionInfo = try await local.request(.version)
        print("Fixture stage: managed controller authenticated")
        session.startConfigDirectoryMonitoringIfNeeded()
        for mode in ["global", "rule"] {
            session.clearAllLogs()
            let reloaded = session.tr("log.action.success", session.tr("log.action_name.reload_config"))
            var reloadIDs = Set<UUID>()
            let capture = session.$errorLogs.sink { entries in
                for entry in entries where entry.source == .clashbar && entry.message == reloaded {
                    reloadIDs.insert(entry.id)
                }
            }
            defer { capture.cancel() }
            session.remoteConfigSources = ["00-test.yaml": "\(http)/subscription/\(mode)"]
            if mode == "global" {
                await session.updateRemoteConfigFile(named: "00-test.yaml")
            } else {
                await session.updateAllRemoteConfigFiles()
            }
            try await Task.sleep(for: .milliseconds(500))
            let actual: ConfigSnapshot = try await local.request(.getConfigs)
            XCTAssertEqual(actual.mode?.lowercased(), mode, "Selected subscription must reach the running core")
            XCTAssertEqual(reloadIDs.count, 1, "A selected subscription update must emit exactly one successful reload")
            XCTAssertEqual(process.status, initialProcess, "Subscription updates must preserve the running process")
        }
        session.stopConfigDirectoryMonitoring()
        let key = "clashbar.tun.stack"
        let preference = session.defaults.object(forKey: key)
        defer { session.defaults.set(preference, forKey: key) }
        session.defaults.removeObject(forKey: key)
        let explicitProfile = await session.preferredTunStackForEnable(using: local)
        XCTAssertNil(explicitProfile, "Keep the explicit stack in the real core's JSON profile")
        await session.selectTunStack(.mixed)
        XCTAssertEqual(session.defaults.string(forKey: key), "mixed")
        await session.reloadConfig()
        let reloaded: ConfigSnapshot = try await local.request(.getConfigs)
        XCTAssertEqual(reloaded.tun?.stack?.lowercased(), "mixed", "Reload must preserve the disabled TUN override")
        XCTAssertEqual(reloaded.tunEnabled, false)
        try await self.verifyProviderRefreshAndConnectionIsolation(
            session, local: local, origin: http, activeTun: env["CLASHBAR_TEST_LOCAL_TUN_BINARY"] != nil)
        print("Fixture stage: provider, targeted close and local TUN read back")
        session.controller = http
        session.ensureAPIClient()
        await session.selectTunStack(.gvisor)
        XCTAssertNotNil(session.settingsErrorMessage)
        XCTAssertEqual(
            session.defaults.string(forKey: key), "mixed",
            "An unconfirmed change must preserve the preference")
        func select(_ address: String, secret: String? = nil) async throws {
            let port = try XCTUnwrap(URLComponents(string: "http://\(address)")?.port)
            let target = RemoteMachine(name: "Fixture", host: "127.0.0.1", port: port, secret: secret)
            session.remoteMachineStore.addMachine(target)
            await session.switchToMachineTarget(.remote(target))
        }
        try await select(current, secret: env["CLASHBAR_TEST_LOCAL_SECRET"])
        let client = try session.clientOrThrow()
        let node = "edge / \u{1F30F}"
        let name = "test (auto) / group"
        let group = ProxyGroup(name: name, all: ["DIRECT", node], testUrl: "\(http)/probe", timeout: 10000)
        do {
            try await client.requestNoResponse(.switchProxy(name: name, target: node))
        } catch APIError.statusCode(404, _) {
            XCTFail("The controller could not resolve the encoded group name")
            return
        }
        await session.refreshNodeLatency(group: group, node: "DIRECT")
        XCTAssertGreaterThan(session.groupLatencies[name]?["DIRECT"] ?? 0, 0)
        await session.refreshNodeLatency(group: group, node: node)
        XCTAssertGreaterThan(session.groupLatencies[name]?[node] ?? 0, 0)
        let disconnect = "\(http)/disconnect"
        do {
            let _: DelayMeasurement = try await client.request(.proxyDelay(name: node, url: disconnect, timeout: 2000))
            XCTFail("The disconnected probe should fail")
        } catch let APIError.statusCode(code, _) {
            XCTAssertEqual(code, 503)
        }
        let failingGroup = ProxyGroup(name: name, all: [node], testUrl: disconnect, timeout: 2000)
        await session.refreshNodeLatency(group: failingGroup, node: node)
        XCTAssertEqual(session.delayValue(group: name, node: node), 0, "HTTP 503 must replace the old node delay")
        XCTAssertEqual(session.delayText(group: name, node: node), session.tr("ui.proxy.latency_failed"))
        await session.refreshNodeLatency(group: group, node: node)
        XCTAssertGreaterThan(session.delayValue(group: name, node: node) ?? 0, 0)
        session.proxyGroups = [group]
        await session.refreshAllGroupLatencies()
        XCTAssertEqual(session.proxyGroups.first { $0.name == name }?.now, node)
        if #available(macOS 14.4, *) {
            try await self.verifyModeShortcuts(session, client: client)
        }

        for stack in [TunStack.gvisor, .mixed, .mips, .system] {
            await session.selectTunStack(stack)
            let readback: ConfigSnapshot = try await client.request(.getConfigs)
            XCTAssertEqual(readback.tun?.stack?.lowercased(), stack.rawValue)
            XCTAssertEqual(readback.tunEnabled, false)
        }
        XCTAssertEqual(session.defaults.string(forKey: key), "mixed")
        let geo = directories.rootDirectoryURL.appendingPathComponent("GeoSite.dat")
        let oldGeo = geoRoot.appendingPathComponent("older/GeoSite.dat")
        let before = try Data(contentsOf: geo)
        await session.updateGeo()
        XCTAssertNil(session.settingsErrorMessage)
        XCTAssertNotEqual(try Data(contentsOf: geo), before)
        XCTAssertEqual(try Data(contentsOf: oldGeo), before)

        let slow = ProxyGroup(name: name, all: [node], testUrl: "\(http)/slow", timeout: 16000)
        let measurement = Task { await session.refreshNodeLatency(group: slow, node: node) }
        let (_, ready) = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "\(http)/wait")))
        XCTAssertEqual((ready as? HTTPURLResponse)?.statusCode, 204)
        try await select(older, secret: XCTUnwrap(env["CLASHBAR_TEST_OLDER_SECRET"]))
        _ = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "\(http)/release")))
        await measurement.value
        XCTAssertNil(session.groupLatencies[name]?[node])
        await session.selectTunStack(.mips)
        XCTAssertNotNil(session.settingsErrorMessage)
        let oldConfig: ConfigSnapshot = try await session.clientOrThrow().request(.getConfigs)
        XCTAssertEqual(oldConfig.tun?.stack?.lowercased(), "system")
        XCTAssertEqual(oldConfig.tunEnabled, false)

        if env["CLASHBAR_TEST_ACTIVE_TUN"] == "1" {
            var stacks = [TunStack.gvisor]
            if let address = env["CLASHBAR_TEST_TUN_CONTROLLER"] {
                try await select(address, secret: XCTUnwrap(env["CLASHBAR_TEST_TUN_SECRET"]))
                stacks.append(.mips)
            }
            let remote = try session.clientOrThrow()
            try await remote.requestNoResponse(.patchConfigs(body: ["tun": .object(["enable": .bool(true)])]))
            let active: ConfigSnapshot = try await remote.request(.getConfigs)
            XCTAssertEqual(active.tunEnabled, true, "The isolated runner must have an active TUN before switching")
            for stack in stacks {
                await session.selectTunStack(stack)
                let switched: ConfigSnapshot = try await remote.request(.getConfigs)
                XCTAssertEqual(switched.tun?.stack?.lowercased(), stack.rawValue)
                XCTAssertEqual(switched.tunEnabled, true)
                XCTAssertNil(session.settingsErrorMessage)
                XCTAssertEqual(session.defaults.string(forKey: key), "mixed")
            }
            try await remote.requestNoResponse(.patchConfigs(body: ["tun": .object(["enable": .bool(false)])]))
        }
    }

    @MainActor
    private func verifyProviderRefreshAndConnectionIsolation(
        _ session: AppSession, local: MihomoAPIClient, origin: String, activeTun: Bool) async throws
    {
        func signal(_ path: String) async throws {
            let url = try XCTUnwrap(URL(string: origin + path))
            let (_, response) = try await URLSession.shared.data(from: url)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        }
        if activeTun {
            try await session.applyTunRuntimeChange(enabled: true)
            print("Fixture stage: local TUN enabled")
            await session.selectTunStack(.gvisor)
            await session.reloadConfig()
            let restored: ConfigSnapshot = try await local.request(.getConfigs)
            XCTAssertEqual(restored.tunEnabled, true, "An active local TUN must survive subscription reload")
            XCTAssertEqual(restored.tun?.stack?.lowercased(), "gvisor")
            await session.selectTunStack(.mips)
            print("Fixture stage: local TUN restored after reloading the profile")
        }
        // The profile on disk has a disabled system stack and rule mode.
        try await local.requestNoResponse(.patchConfigs(body: ["mode": .string("direct"), "log-level": .string("info")]))
        let before: ProviderSummary = try await local.request(.ruleProviders)
        XCTAssertEqual(before.providers["audit"]?.ruleCount, 1)
        try await signal("/advance-rules")
        try await signal("/open-pair")
        let open: ConnectionsSnapshot = try await local.request(.connections(interval: nil))
        let port = try XCTUnwrap(URL(string: origin)?.port)
        let tunnels = open.connections.filter { $0.metadata?.destinationPort == port }
        XCTAssertEqual(tunnels.count, 2, "Both test tunnels must reach the loopback origin")
        let logged = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                session.errorLogs.contains { $0.source == .mihomo && $0.message.contains("[TCP]") && $0.message.contains(":\(port)") }
            }
        }, object: nil)
        let received = await XCTWaiter.fulfillment(of: [logged], timeout: 5)
        XCTAssertEqual(received, .completed, "Real proxy traffic must produce an in-memory process log")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: session.workingDirectoryManager.logsDirectoryURL.path), [])
        session.enqueueProviderRefresh(trigger: .restart)
        await session.providerRefreshTask?.value
        let after: ConfigSnapshot = try await local.request(.getConfigs)
        XCTAssertEqual(after.mode?.lowercased(), "direct", "Provider refresh must preserve live mode")
        XCTAssertEqual(after.tunEnabled, activeTun, "Provider refresh must preserve the TUN switch")
        XCTAssertEqual(after.tun?.stack?.lowercased(), activeTun ? "mips" : "mixed", "Provider refresh must preserve the stack")
        let providers: ProviderSummary = try await local.request(.ruleProviders)
        XCTAssertEqual(providers.providers["audit"]?.ruleCount, 2, "Provider data must still refresh")
        if tunnels.count == 2 {
            await session.closeConnection(id: tunnels[0].id)
            let remaining: ConnectionsSnapshot = try await local.request(.connections(interval: nil))
            XCTAssertFalse(remaining.connections.contains { $0.id == tunnels[0].id })
            XCTAssertTrue(remaining.connections.contains { $0.id == tunnels[1].id }, "Closing one UUID must leave its peer alive")
        }
        try await signal("/close-pair")
        if activeTun { try await session.applyTunRuntimeChange(enabled: false) }
        await session.selectTunStack(.mixed)
    }

    @available(macOS 14.4, *)
    @MainActor
    private func verifyModeShortcuts(_ session: AppSession, client: MihomoAPIClient) async throws {
        XCTAssertTrue(session.isModeSwitchEnabled)
        let menu = NSHostingMenu(rootView: CoreModeMenuItems(session: session))
        let shortcuts: [(String, UInt16, CoreMode)] = [("2", 19, .global), ("3", 20, .direct), ("1", 18, .rule)]
        for (key, keyCode, mode) in shortcuts {
            menu.update()
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.control, .command],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode))
            guard menu.performKeyEquivalent(with: event) else {
                XCTFail("Mode shortcut must dispatch through the native menu")
                return
            }
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                MainActor.assumeIsolated { session.currentMode == mode && !session.modeSwitchInFlight }
            }, object: nil)
            let result = await XCTWaiter.fulfillment(of: [settled], timeout: 5)
            XCTAssertEqual(result, .completed)
            let snapshot: ConfigSnapshot = try await client.request(.getConfigs)
            XCTAssertEqual(snapshot.mode?.lowercased(), mode.rawValue)
        }
    }
}
