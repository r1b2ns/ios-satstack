import Foundation

// MARK: - Links

/// Public links of the project.
enum ProjectLinks {
    /// The project's source code repository.
    // A valid literal URL, so `URL(string:)` cannot return nil here.
    static let sourceCode = URL(string: "https://github.com/r1b2ns/ios-satstack")!
}

// MARK: - UiState

struct AboutUiState {
    /// The name shown under the app icon.
    var appName: String = ""
    /// Marketing version (`CFBundleShortVersionString`).
    var version: String = ""
    /// Build number (`CFBundleVersion`).
    var build: String = ""
    /// The Bitcoin network this build uses (signet in Debug, mainnet in Release).
    var networkName: String = ""
    /// The project's source code repository.
    var sourceCodeURL: URL = ProjectLinks.sourceCode
}

// MARK: - Protocol

@MainActor
protocol AboutViewModelProtocol: ObservableObject {
    var uiState: AboutUiState { get set }
}

// MARK: - ViewModel

@MainActor
final class AboutViewModel: AboutViewModelProtocol {

    @Published var uiState: AboutUiState

    /// - Parameters:
    ///   - infoDictionary: The app's Info.plist values (name, version and build).
    ///   - isMainnet: Whether this build uses Bitcoin mainnet (`NetworkConfig`).
    init(
        infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:],
        isMainnet: Bool = NetworkConfig.isMainnet
    ) {
        let placeholder = "—"
        let displayName = infoDictionary["CFBundleDisplayName"] as? String
        let bundleName = infoDictionary["CFBundleName"] as? String
        uiState = AboutUiState(
            appName: Self.nonEmpty(displayName) ?? Self.nonEmpty(bundleName) ?? "SatStack",
            version: Self.nonEmpty(infoDictionary["CFBundleShortVersionString"] as? String) ?? placeholder,
            build: Self.nonEmpty(infoDictionary["CFBundleVersion"] as? String) ?? placeholder,
            networkName: isMainnet ? "Mainnet" : "Signet",
            sourceCodeURL: ProjectLinks.sourceCode
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
