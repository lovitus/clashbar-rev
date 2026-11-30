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
        _ = try await process.startAsync(
            configPath: directories.configDirectoryURL.appendingPathComponent("00-test.yaml").path,
            controller: current)
        defer {
            session.cancelPolling()
            process.stop()
        }
        session.controller = current
        session.ensureAPIClient()
        let key = "clashbar.tun.stack"
        let preference = session.defaults.object(forKey: key)
        defer { session.defaults.set(preference, forKey: key) }
        session.defaults.removeObject(forKey: key)
        await session.selectTunStack(.mixed)
        XCTAssertEqual(session.defaults.string(forKey: key), "mixed")
        func select(_ address: String) async throws {
            let port = try XCTUnwrap(URLComponents(string: "http://\(address)")?.port)
            let target = RemoteMachine(name: "Fixture", host: "127.0.0.1", port: port)
            session.remoteMachineStore.addMachine(target)
            await session.switchToMachineTarget(.remote(target))
        }
        try await select(current)
        let client = try session.clientOrThrow()
        let node = "edge / \u{1F30F}"
        let name = "test / group"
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
        session.proxyGroups = [group]
        await session.refreshAllGroupLatencies()
        XCTAssertEqual(session.proxyGroups.first { $0.name == name }?.now, node)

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
        try await select(older)
        _ = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "\(http)/release")))
        await measurement.value
        XCTAssertNil(session.groupLatencies[name]?[node])
        await session.selectTunStack(.mips)
        XCTAssertNotNil(session.settingsErrorMessage)
        let oldConfig: ConfigSnapshot = try await session.clientOrThrow().request(.getConfigs)
        XCTAssertEqual(oldConfig.tun?.stack?.lowercased(), "system")
        XCTAssertEqual(oldConfig.tunEnabled, false)
    }
}
