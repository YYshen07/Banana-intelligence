import Foundation
import Testing

@testable import BananaCore
@testable import BananaMLX

@Suite struct BridgeRelayTests {
    let request = try! JSONEncoder().encode(BridgeRequest(id: 1, type: "translateBatch", texts: ["hi there"]))

    func translations(_ data: Data) throws -> [String]? {
        try JSONDecoder().decode(BridgeResponse.self, from: data).translations
    }

    @Test func forwardsToTheRunningApp() async throws {
        let appHandler = BridgeHandler(engine: MockEngine(name: "app")) { AppSettings() }
        let server = BridgeServer { await appHandler.handle(data: $0) }
        let endpoint = try await server.start()
        defer { server.stop() }
        let relay = BridgeRelay(endpoint: { endpoint }) { BridgeHandler(engine: MockEngine(name: "standalone")) { AppSettings() } }
        #expect(try translations(await relay.handle(request)) == ["[app]hi there"])
    }

    @Test func fallsBackToInProcessEnginesWhenTheAppIsNotRunning() async throws {
        let none = BridgeRelay(endpoint: { nil }) { BridgeHandler(engine: MockEngine(name: "standalone")) { AppSettings() } }
        #expect(try translations(await none.handle(request)) == ["[standalone]hi there"])
        let stale = BridgeRelay(endpoint: { BridgeEndpoint(port: 1, token: "x") }) {
            BridgeHandler(engine: MockEngine(name: "standalone")) { AppSettings() }
        }
        #expect(try translations(await stale.handle(request)) == ["[standalone]hi there"])
    }
}
