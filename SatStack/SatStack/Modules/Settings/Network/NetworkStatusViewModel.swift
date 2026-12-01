import Foundation
import Network
import os

// MARK: - Models

/// Connection status for a single network endpoint.
enum ConnectionStatus {
    case checking
    case connected
    case disconnected

    /// The status in words, used by the legend and read by VoiceOver.
    var label: LocalizedStringResource {
        switch self {
        case .checking:
            return LocalizedStringResource("Checking", comment: "NetworkStatusView — legend item and status of an endpoint being checked")
        case .connected:
            return LocalizedStringResource("Connected", comment: "NetworkStatusView — legend item and status of a reachable endpoint")
        case .disconnected:
            return LocalizedStringResource("Unreachable", comment: "NetworkStatusView — legend item and status of an unreachable endpoint")
        }
    }

    /// SF Symbol that replaces the colored dot when "Differentiate Without Color" is on.
    var symbolName: String {
        switch self {
        case .checking:     return "ellipsis.circle.fill"
        case .connected:    return "checkmark.circle.fill"
        case .disconnected: return "xmark.circle.fill"
        }
    }
}

/// A network endpoint the app connects to, with its live connection status.
struct NetworkEndpoint: Identifiable {
    let id = UUID()
    let name: String
    let url: String
    var status: ConnectionStatus = .checking
}

// MARK: - UI State

struct NetworkStatusUiState {
    var endpoints: [NetworkEndpoint] = []
}

// MARK: - Protocol

@MainActor
protocol NetworkStatusViewModelProtocol: ObservableObject {
    var uiState: NetworkStatusUiState { get set }
    func checkConnectivity() async
}

// MARK: - ViewModel

@MainActor
final class NetworkStatusViewModel: NetworkStatusViewModelProtocol {

    @Published var uiState = NetworkStatusUiState()

    private let prober: EndpointProbing

    // MARK: - Init

    /// - Parameters:
    ///   - settings: The network of the build, whose Esplora and explorer URLs are listed.
    ///   - infoDictionary: The Info.plist values of the build: the push server
    ///     (`MempoolMonitorScheme` / `MempoolMonitorHost`) and, with wallets, the
    ///     Electrum server (`BDKElectrumHost`).
    ///   - prober: Checks whether each endpoint is reachable.
    init(
        settings: NetworkSettings = NetworkConfig.current,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        prober: EndpointProbing = NetworkEndpointProber()
    ) {
        self.prober = prober
        uiState.endpoints = Self.buildEndpoints(settings: settings, infoDictionary: infoDictionary)
    }

    // MARK: - Connectivity

    /// Pings every endpoint and updates its status individually.
    func checkConnectivity() async {
        // Reset all to checking
        for index in uiState.endpoints.indices {
            uiState.endpoints[index].status = .checking
        }

        let prober = self.prober
        await withTaskGroup(of: (Int, ConnectionStatus).self) { group in
            for (index, endpoint) in uiState.endpoints.enumerated() {
                group.addTask {
                    (index, await prober.status(of: endpoint))
                }
            }

            for await (index, status) in group {
                guard index < uiState.endpoints.count else { continue }
                uiState.endpoints[index].status = status
            }
        }
    }

    // MARK: - Endpoints

    /// The endpoints the build connects to, for the given configuration.
    static func buildEndpoints(settings: NetworkSettings, infoDictionary: [String: Any]?) -> [NetworkEndpoint] {
        var endpoints: [NetworkEndpoint] = [
            NetworkEndpoint(
                name: "Esplora API",
                url: settings.esploraURL
            )
        ]

        #if WALLET_ENABLED
        // Electrum is only used for wallet synchronisation.
        let electrumHost = NetworkConfig.resolveElectrumHost(infoDictionary: infoDictionary, isMainnet: settings.isMainnet)
        endpoints.append(
            NetworkEndpoint(
                name: String(localized: "Electrum Server"),
                url: "ssl://\(electrumHost)"
            )
        )
        #endif

        endpoints.append(
            NetworkEndpoint(
                name: String(localized: "Mempool Explorer"),
                url: settings.mempoolExplorerURL
            )
        )

        // Mempool Monitor push server (MEMPOOL_MONITOR_HOST in Configs/Debug|Release.xcconfig)
        if let host = NetworkSettings.nonEmptyString(infoDictionary?["MempoolMonitorHost"]) {
            let scheme = NetworkSettings.nonEmptyString(infoDictionary?["MempoolMonitorScheme"]) ?? "http"
            endpoints.append(
                NetworkEndpoint(
                    name: String(localized: "Push Notification Server"),
                    url: "\(scheme)://\(host)"
                )
            )
        }

        return endpoints
    }
}

// MARK: - Probing

/// Checks whether an endpoint is reachable.
///
/// Behind a protocol so `NetworkStatusViewModel` can be tested without network calls.
protocol EndpointProbing: Sendable {
    func status(of endpoint: NetworkEndpoint) async -> ConnectionStatus
}

/// Probes endpoints over the network: a HEAD request for `http(s)` URLs and a TLS
/// connection for Electrum-style `ssl://host:port` URLs, each with a 5 second timeout.
struct NetworkEndpointProber: EndpointProbing {

    /// Checks connectivity for a single endpoint. Runs off the main actor.
    func status(of endpoint: NetworkEndpoint) async -> ConnectionStatus {
        if endpoint.url.hasPrefix("ssl://") {
            return await pingTCP(endpoint.url)
        } else {
            return await pingHTTP(endpoint.url)
        }
    }

    /// HTTP/HTTPS connectivity check via a lightweight HEAD request.
    private func pingHTTP(_ urlString: String) async -> ConnectionStatus {
        guard let url = URL(string: urlString) else { return .disconnected }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse,
               (200...399).contains(http.statusCode) {
                return .connected
            }
            return .disconnected
        } catch {
            Log.print.warning("[NetworkStatus] HTTP ping failed for \(urlString): \(error.localizedDescription)")
            return .disconnected
        }
    }

    /// The host and port of an `ssl://host:port` URL, or `nil` when it has no valid port.
    static func tcpTarget(from urlString: String) -> (host: String, port: NWEndpoint.Port)? {
        let stripped = urlString.replacingOccurrences(of: "ssl://", with: "")
        let parts = stripped.split(separator: ":")
        guard parts.count == 2,
              let portNumber = UInt16(parts[1]),
              let port = NWEndpoint.Port(rawValue: portNumber) else {
            return nil
        }
        return (String(parts[0]), port)
    }

    /// TCP/TLS connectivity check for Electrum-style `ssl://host:port` endpoints.
    private func pingTCP(_ urlString: String) async -> ConnectionStatus {
        guard let (host, port) = Self.tcpTarget(from: urlString) else {
            return .disconnected
        }

        return await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: port,
                using: .tls
            )

            let queue = DispatchQueue(label: "network.status.tcp")
            // The state handler and the timeout can both finish the check; the lock
            // makes sure only the first one resumes the continuation.
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (ConnectionStatus) -> Void = { status in
                let isFirst = resumed.withLock { (alreadyResumed: inout Bool) -> Bool in
                    guard !alreadyResumed else { return false }
                    alreadyResumed = true
                    return true
                }
                guard isFirst else { return }
                connection.cancel()
                continuation.resume(returning: status)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.connected)
                case .failed, .cancelled:
                    finish(.disconnected)
                default:
                    break
                }
            }

            connection.start(queue: queue)

            // Timeout after 5 seconds
            queue.asyncAfter(deadline: .now() + 5) {
                finish(.disconnected)
            }
        }
    }
}
