import Network
import XCTest
@testable import SatStack

/// Covers the Network screen: the endpoints listed for each build configuration and
/// how their statuses follow a connectivity check. A stub prober stands in for the
/// network, so no test makes a request.
@MainActor
final class NetworkStatusViewModelTests: XCTestCase {

    // MARK: - Doubles

    /// Answers each endpoint with the status configured for its URL (`.disconnected`
    /// otherwise) and records what it was asked.
    private final class StubProber: EndpointProbing, @unchecked Sendable {
        private let lock = NSLock()
        private var statuses: [String: ConnectionStatus]
        private var probed: [NetworkEndpoint] = []

        init(_ statuses: [String: ConnectionStatus] = [:]) {
            self.statuses = statuses
        }

        func setStatuses(_ statuses: [String: ConnectionStatus]) {
            lock.withLock { self.statuses = statuses }
        }

        var probedEndpoints: [NetworkEndpoint] { lock.withLock { probed } }

        func status(of endpoint: NetworkEndpoint) async -> ConnectionStatus {
            lock.withLock {
                probed.append(endpoint)
                return statuses[endpoint.url] ?? .disconnected
            }
        }
    }

    // MARK: - Fixtures

    private nonisolated static let signet = NetworkSettings(isMainnet: false, mempoolBase: "mempool.space/signet")
    private nonisolated static let mainnet = NetworkSettings(isMainnet: true, mempoolBase: "mempool.space")

    /// The push server values of a Debug build.
    private nonisolated static let debugInfo: [String: String] = [
        "MempoolMonitorScheme": "https",
        "MempoolMonitorHost": "api-dev.example.com"
    ]

    private func makeSUT(
        settings: NetworkSettings = signet,
        info: [String: Any]? = debugInfo,
        prober: StubProber = StubProber()
    ) -> NetworkStatusViewModel {
        NetworkStatusViewModel(settings: settings, infoDictionary: info, prober: prober)
    }

    // MARK: - Endpoints per configuration

    /// Debug builds compile the wallet, so the Electrum server is listed too.
    func test_endpoints_debugConfiguration_listsSignetServers() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.endpoints.map(\.url), [
            "https://mempool.space/signet/api",
            "ssl://mempool.space:60602",
            "https://mempool.space/signet",
            "https://api-dev.example.com"
        ])
        XCTAssertEqual(sut.uiState.endpoints.first?.name, "Esplora API")
    }

    func test_endpoints_releaseConfiguration_listsMainnetServers() {
        let sut = makeSUT(settings: Self.mainnet, info: [
            "MempoolMonitorScheme": "https",
            "MempoolMonitorHost": "api.example.com"
        ])

        XCTAssertEqual(sut.uiState.endpoints.map(\.url), [
            "https://mempool.space/api",
            "ssl://electrum.blockstream.info:50002",
            "https://mempool.space",
            "https://api.example.com"
        ])
    }

    func test_endpoints_useTheConfiguredElectrumHost() {
        var info = Self.debugInfo
        info["BDKElectrumHost"] = "electrum.example.com:50002"

        let sut = makeSUT(info: info)

        XCTAssertTrue(sut.uiState.endpoints.map(\.url).contains("ssl://electrum.example.com:50002"))
    }

    func test_endpoints_withoutAPushServer_leaveItOut() {
        for info in [nil, [:], ["MempoolMonitorScheme": "https", "MempoolMonitorHost": ""]] as [[String: Any]?] {
            let urls = makeSUT(info: info).uiState.endpoints.map(\.url)

            XCTAssertEqual(urls.count, 3, "\(String(describing: info))")
            XCTAssertFalse(urls.contains { $0.contains("example.com") })
        }
    }

    func test_endpoints_pushServerWithoutAScheme_usesHTTP() {
        let sut = makeSUT(info: ["MempoolMonitorHost": "localhost:3000"])

        XCTAssertEqual(sut.uiState.endpoints.last?.url, "http://localhost:3000")
    }

    func test_endpoints_startAsChecking() {
        let sut = makeSUT()

        XCTAssertTrue(sut.uiState.endpoints.allSatisfy { $0.status == .checking })
    }

    // MARK: - checkConnectivity

    func test_checkConnectivity_showsTheStatusOfEachEndpoint() async {
        let prober = StubProber([
            "https://mempool.space/signet/api": .connected,
            "https://mempool.space/signet": .connected
        ])
        let sut = makeSUT(prober: prober)

        await sut.checkConnectivity()

        let statuses = Dictionary(uniqueKeysWithValues: sut.uiState.endpoints.map { ($0.url, $0.status) })
        XCTAssertEqual(statuses["https://mempool.space/signet/api"], .connected)
        XCTAssertEqual(statuses["https://mempool.space/signet"], .connected)
        XCTAssertEqual(statuses["ssl://mempool.space:60602"], .disconnected)
        XCTAssertEqual(statuses["https://api-dev.example.com"], .disconnected)
    }

    func test_checkConnectivity_probesEveryEndpointOnce() async {
        let prober = StubProber()
        let sut = makeSUT(prober: prober)

        await sut.checkConnectivity()

        XCTAssertEqual(prober.probedEndpoints.map(\.url).sorted(), sut.uiState.endpoints.map(\.url).sorted())
    }

    func test_checkConnectivity_again_startsFromCheckingAndShowsTheNewResult() async {
        let prober = StubProber(["https://mempool.space/signet/api": .connected])
        let sut = makeSUT(prober: prober)
        await sut.checkConnectivity()

        prober.setStatuses(["https://mempool.space/signet/api": .disconnected])
        await sut.checkConnectivity()

        let secondRun = prober.probedEndpoints.suffix(sut.uiState.endpoints.count)
        XCTAssertTrue(secondRun.allSatisfy { $0.status == .checking }, "Every status is reset before a new check")
        XCTAssertEqual(sut.uiState.endpoints.first?.status, .disconnected)
    }

    // MARK: - NetworkEndpointProber

    func test_tcpTarget_parsesHostAndPort() throws {
        let target = try XCTUnwrap(NetworkEndpointProber.tcpTarget(from: "ssl://mempool.space:60602"))

        XCTAssertEqual(target.host, "mempool.space")
        XCTAssertEqual(target.port, NWEndpoint.Port(rawValue: 60602))
    }

    func test_tcpTarget_rejectsAURLWithoutAValidPort() {
        for url in ["ssl://mempool.space", "ssl://mempool.space:port", "ssl://mempool.space:70000", "ssl://a:1:2"] {
            XCTAssertNil(NetworkEndpointProber.tcpTarget(from: url), url)
        }
    }

    /// Malformed URLs are reported unreachable before any connection is attempted.
    func test_prober_malformedURLs_areUnreachableWithoutConnecting() async {
        let prober = NetworkEndpointProber()

        let tcp = await prober.status(of: NetworkEndpoint(name: "Electrum", url: "ssl://no-port"))
        let http = await prober.status(of: NetworkEndpoint(name: "Esplora", url: ""))

        XCTAssertEqual(tcp, .disconnected)
        XCTAssertEqual(http, .disconnected)
    }
}
