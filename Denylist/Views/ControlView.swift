import SwiftUI

/// "Control & Security" tab: filtering switches plus security and privacy options, grouped under a title
/// per category, with every setting visible at once. Opening the tab loads all three sources together, and
/// a category shows a spinner under its title until its data has arrived.
struct ControlView: View {
    let control: ControlViewModel
    /// False on view-only profiles: categories can still be opened and read, but not changed.
    let canEdit: Bool

    @State private var newTLD = ""

    private static let fade = Animation.easeInOut(duration: 0.2)

    private var parental: ParentalViewModel { control.parental }
    private var security: SecurityViewModel { control.security }

    var body: some View {
        VStack(spacing: 10) {
            // Offline with the last loaded options still on screen: a slim banner, not an error.
            if control.isOffline && !control.states.values.contains(.failed) {
                OfflineBanner(savedAt: control.lastLoadedAt) { Task { await control.reload() } }
                    .transition(.opacity)
            }

            if let message = control.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isSettled {
                // Everything is ready: one card per category.
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(ControlSection.parentalSections + ControlSection.securitySections) { card(for: $0) }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.automatic)
            } else {
                // Nothing is shown until every setting has arrived, so the tab doesn't fill in piece by piece.
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading settings…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Loads all three sources together when the tab opens, and again after a profile switch clears them.
        .task(id: needsLoad) {
            guard needsLoad else { return }
            async let parental: Void = control.load(.parental)
            async let security: Void = control.load(.security)
            async let privacy: Void = control.load(.privacy)
            _ = await (parental, security, privacy)
        }
        .animation(Self.fade, value: isSettled)
        .animation(Self.fade, value: control.states)
        .animation(Self.fade, value: security.tlds)
        .animation(Self.fade, value: control.isOffline)
    }

    private static let sources: [ControlSource] = [.parental, .security, .privacy]

    /// True while some source has not been loaded yet (first open, or after a profile switch).
    private var needsLoad: Bool {
        Self.sources.contains { control.state(of: $0) == .idle }
    }

    /// True once every source has an answer (loaded or failed), so the cards can be shown together.
    private var isSettled: Bool {
        Self.sources.allSatisfy { control.state(of: $0) == .loaded || control.state(of: $0) == .failed }
    }

    // MARK: Category cards

    /// A category: its title, then its settings, on a soft rounded background.
    private func card(for section: ControlSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 10) {
                switch control.state(of: section) {
                case .loaded:
                    content(for: section)
                        .disabled(!canEdit)
                case .failed where control.isOffline:
                    OfflineBanner(savedAt: nil) { Task { await control.load(section.source) } }
                case .failed:
                    // The reason and the way out, inside the category that failed.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label(control.failures[section.source] ?? "Couldn’t load this section.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        Button("Try Again") { Task { await control.load(section.source) } }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                case .idle, .loading:
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .blockCard()
    }

    // MARK: Category content

    @ViewBuilder
    private func content(for section: ControlSection) -> some View {
        switch section {
        case .filtering:
            ForEach(ParentalToggle.allCases) { toggle in
                switchRow(title: toggle.title, note: toggle.note,
                          isOn: Binding(get: { parental.isEnabled(toggle) },
                                        set: { value in Task { await parental.setEnabled(value, for: toggle) } }))
            }
        case .security:
            ForEach(SecurityToggle.allCases) { toggle in
                switchRow(title: toggle.title, note: toggle.note,
                          isOn: Binding(get: { security.isEnabled(toggle) },
                                        set: { value in Task { await security.setEnabled(value, for: toggle) } }))
            }
        case .privacy:
            ForEach(PrivacyToggle.allCases) { toggle in
                switchRow(title: toggle.title, note: toggle.note,
                          isOn: Binding(get: { security.isEnabled(toggle) },
                                        set: { value in Task { await security.setEnabled(value, for: toggle) } }))
            }
        case .natives:
            ForEach(NativeTracker.allCases) { native in
                switchRow(title: native.title, note: nil,
                          isOn: Binding(get: { security.isEnabled(native) },
                                        set: { value in Task { await security.setEnabled(value, for: native) } }))
            }
        case .tlds:
            ForEach(security.tlds, id: \.self) { tld in
                HStack {
                    Text(".\(tld)")
                    Spacer()
                    Button {
                        Task { await security.removeTLD(tld) }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Unblock .\(tld)")
                    .accessibilityLabel("Unblock .\(tld)")
                }
            }
            HStack {
                TextField("Add a TLD, such as zip", text: $newTLD)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addTLD)
                Button("Add", action: addTLD)
                    .buttonStyle(.borderedProminent)
                    .disabled(newTLD.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: Rows

    private func switchRow(title: String, note: String?, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).fontWeight(.medium).lineLimit(1)
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    // MARK: Actions

    private func addTLD() {
        let value = newTLD
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        newTLD = ""
        Task { await security.addTLD(value) }
    }
}
