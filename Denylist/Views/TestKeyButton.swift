import SwiftUI

/// The "Test" button for the API key. It also shows the result of the last test (profiles found, or
/// failure) in its own label, so the outcome appears right where the user clicked.
struct TestKeyButton: View {
    let flow: CredentialsFlow

    var body: some View {
        Button {
            Task { await flow.test() }
        } label: {
            label
        }
        .disabled(flow.isBusy || flow.apiKey.isEmpty)
        .animation(.easeInOut(duration: 0.2), value: flow.testOutcome)
        .animation(.easeInOut(duration: 0.2), value: flow.isTesting)
    }

    @ViewBuilder
    private var label: some View {
        if flow.isTesting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Testing…")
            }
        } else {
            switch flow.testOutcome {
            case .connected(let count):
                Label("Connected · \(countText(count, "profile"))",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed:
                Label("Failed", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            case nil:
                Text("Test")
            }
        }
    }
}
