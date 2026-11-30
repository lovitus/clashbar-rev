import Foundation

struct DefaultProxyRepository: ProxyRepository {
    private let transport: any MihomoAPITransporting

    init(transport: any MihomoAPITransporting) {
        self.transport = transport
    }

    func switchProxy(group: String, target: String) async throws {
        try await self.transport.requestNoResponse(.switchProxy(name: group, target: target))
    }

    func measureGroupLatency(group: String, url: String, timeout: Int) async throws -> GroupDelayMeasurement {
        try await self.transport.request(.groupDelay(name: group, url: url, timeout: timeout))
    }

    func measureNodeLatency(node: String, url: String, timeout: Int) async throws -> Int {
        let result: DelayMeasurement = try await self.transport.request(.proxyDelay(
            name: node,
            url: url,
            timeout: timeout))
        return result.delay
    }
}
