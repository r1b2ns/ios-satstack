import SwiftUI

// MARK: - SeedVerificationView

/// Asks the user for a few words of the seed phrase they just wrote down, by position.
///
/// Shown after "I've saved my seed phrase" in the wallet creation flow; `onVerified`
/// (which adds the wallet) only runs once every requested word is correct.
struct SeedVerificationView: View {

    let verification: SeedPhraseVerification
    let onVerified: () -> Void

    @State private var answers: [String]
    @State private var hasIncorrectAnswers = false
    @FocusState private var focusedField: Int?

    init(verification: SeedPhraseVerification, onVerified: @escaping () -> Void) {
        self.verification = verification
        self.onVerified = onVerified
        _answers = State(initialValue: Array(repeating: "", count: verification.positions.count))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                buildInstructions()
                buildWordFields()
                if hasIncorrectAnswers {
                    buildErrorLabel()
                }
                buildVerifyButton()
            }
            .padding(24)
        }
        .navigationTitle("Verify Seed Phrase")
        .navigationBarTitleDisplayMode(.inline)
        .seedPhrasePrivacyShield()
        .onAppear { focusedField = 0 }
    }

    // MARK: - Builders

    private func buildInstructions() -> some View {
        Text("To make sure your backup is correct, enter these words from your seed phrase.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func buildWordFields() -> some View {
        VStack(spacing: 12) {
            ForEach(Array(verification.positions.enumerated()), id: \.offset) { index, position in
                buildWordField(index: index, position: position)
            }
        }
    }

    private func buildWordField(index: Int, position: Int) -> some View {
        HStack(spacing: 12) {
            Text("Word #\(position + 1)")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .frame(minWidth: 80, alignment: .leading)

            TextField("Word", text: $answers[index])
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(index == answers.count - 1 ? .done : .next)
                .focused($focusedField, equals: index)
                .onSubmit { focusedField = index + 1 < answers.count ? index + 1 : nil }
                .onChange(of: answers[index]) { _, _ in hasIncorrectAnswers = false }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func buildErrorLabel() -> some View {
        Label("Some words don't match your seed phrase. Check your backup and try again.", systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
    }

    private func buildVerifyButton() -> some View {
        let isComplete = answers.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return Button {
            focusedField = nil
            if verification.isVerified(by: answers) {
                onVerified()
            } else {
                hasIncorrectAnswers = true
            }
        } label: {
            Text("Verify")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(isComplete ? Color.orange : Color.gray.opacity(0.4))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .disabled(!isComplete)
        .padding(.top, 8)
    }
}
