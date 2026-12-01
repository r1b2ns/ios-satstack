import SwiftUI
import UIKit

// MARK: - Public API

extension View {

    /// Covers the view with an opaque shield while the app is not active — so the
    /// app-switcher snapshot never contains it — and while the screen is being recorded,
    /// mirrored or AirPlayed (`UITraitCollection.sceneCaptureState`).
    ///
    /// Apply to every screen that shows a seed phrase.
    func seedPhrasePrivacyShield() -> some View {
        modifier(SeedPhrasePrivacyShield())
    }
}

// MARK: - SeedPhrasePrivacyShield

private struct SeedPhrasePrivacyShield: ViewModifier {

    @Environment(\.scenePhase) private var scenePhase
    @State private var isScreenCaptured = false

    func body(content: Content) -> some View {
        content
            .background(SceneCaptureObserver(isCaptured: $isScreenCaptured))
            .overlay {
                if scenePhase != .active || isScreenCaptured {
                    buildShield()
                }
            }
    }

    private func buildShield() -> some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "eye.slash.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Seed phrase hidden")
                    .font(.headline)
                Text("It is hidden while the app is in the background or the screen is being recorded or shared.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - SceneCaptureObserver

/// Reports whether the hosting window scene is being captured (screen recording,
/// mirroring, AirPlay) and keeps reporting as that changes.
private struct SceneCaptureObserver: UIViewRepresentable {

    @Binding var isCaptured: Bool

    func makeUIView(context: Context) -> SceneCaptureObservingView {
        let view = SceneCaptureObservingView()
        view.onChange = { isCaptured = $0 }
        return view
    }

    func updateUIView(_ uiView: SceneCaptureObservingView, context: Context) {
        uiView.onChange = { isCaptured = $0 }
    }
}

/// Invisible view that observes the `sceneCaptureState` trait it inherits from its window scene.
private final class SceneCaptureObservingView: UIView {

    var onChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        registerForTraitChanges([UITraitSceneCaptureState.self]) { (view: SceneCaptureObservingView, _: UITraitCollection) in
            view.reportCaptureState()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportCaptureState()
    }

    private func reportCaptureState() {
        let isCaptured = traitCollection.sceneCaptureState == .active
        // Never mutate SwiftUI state from inside a view update or layout pass.
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(isCaptured)
        }
    }
}
