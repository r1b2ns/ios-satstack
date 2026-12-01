import UIKit

// MARK: - SeedPasteboard

/// The pasteboard operations the import screen needs. `UIPasteboard` conforms;
/// tests use a fake.
protocol SeedPasteboard: AnyObject {
    var string: String? { get }
    var changeCount: Int { get }
    func clearContents()
}

extension UIPasteboard: SeedPasteboard {

    /// Removes every item from the pasteboard.
    func clearContents() {
        items = []
    }
}

// MARK: - SeedClipboard

/// Pastes import input without leaving a seed phrase behind on the pasteboard.
enum SeedClipboard {

    /// Returns the pasteboard text for the import field, or `nil` when there is none.
    ///
    /// When the text is a seed phrase it is removed from the pasteboard straight away —
    /// unless something else was copied in the meantime — so it cannot linger there for
    /// other apps, Universal Clipboard or a later paste. Extended public keys and addresses
    /// are not secret and stay on the pasteboard.
    static func paste(from pasteboard: SeedPasteboard) -> String? {
        let changeCountBeforeRead = pasteboard.changeCount
        guard let text = pasteboard.string, !text.isEmpty else { return nil }

        if WalletsViewModel.isSeedPhraseInput(text), pasteboard.changeCount == changeCountBeforeRead {
            pasteboard.clearContents()
            Log.print.info("Pasted seed phrase cleared from the pasteboard.")
        }
        return text
    }
}
