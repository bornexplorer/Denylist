import SwiftUI

/// Big input box for adding one or many domains. The placeholder lives inside the box.
struct AddDomainsView: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.body.monospaced())
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Add one domain, or paste many.")
                        Text("Separate multiple domains with commas or new lines.")
                        Text("example.com, tracker.example.net")
                            .padding(.top, 4)
                    }
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 15)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            .onAppear { focused = true }
            .accessibilityLabel("Domains to add")
    }
}
