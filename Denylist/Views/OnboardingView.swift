import SwiftUI

/// Welcome screen shown until an API key is saved: a big hero, what the app can do, and the one step
/// needed to start (the API key).
struct OnboardingView: View {
    let preferences: AppPreferences
    let onConnected: () -> Void

    @State private var flow: CredentialsFlow
    /// The chosen way to use the app. It is applied when the user continues, because switching modes
    /// rebuilds the whole interface and would throw away the API key typed so far.
    @State private var chosenMode: AppMode
    /// Drives the one entrance animation: the hero settles in when the screen appears.
    @State private var appeared = false

    /// NextDNS account page, where the API key is shown.
    private static let accountURL = URL(string: "https://my.nextdns.io/account")!

    private struct Feature: Identifiable {
        let id: String
        let detail: String
        let systemImage: String
        let tint: Color
    }

    private static let features = [
        Feature(id: "Deny List", detail: "Block any domain on every device that uses your profile.",
                systemImage: "nosign", tint: .red),
        Feature(id: "Allow List", detail: "Keep trusted sites reachable, no matter what else is blocked.",
                systemImage: "checkmark.shield", tint: .green),
        Feature(id: "Devices", detail: "See which devices used your profile, and how many queries each one sent.",
                systemImage: "laptopcomputer.and.iphone", tint: .blue),
        Feature(id: "Control & Security", detail: "Filtering, security, and privacy options in one place.",
                systemImage: "slider.horizontal.3", tint: .orange),
    ]

    init(settings: SettingsStore, preferences: AppPreferences, profiles: ProfilesViewModel,
         onConnected: @escaping () -> Void) {
        self.preferences = preferences
        self.onConnected = onConnected
        _chosenMode = State(initialValue: preferences.appMode)
        _flow = State(initialValue: CredentialsFlow(settings: settings, profiles: profiles))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    hero
                    featureGrid
                    modeChoice
                    setupCard
                }
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)

            Label("Your key stays on this Mac, inside the app’s sandbox. Denylist contacts api.nextdns.io (and GitHub, to look for new versions) and uses no analytics or tracking.",
                  systemImage: "lock.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.72)) { appeared = true }
        }
    }

    // MARK: Pieces

    /// A large shield on a soft glow, then the name and a short description of the app.
    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                // Soft glow behind the icon.
                Circle()
                    .fill(RadialGradient(colors: [Color.accentColor.opacity(0.35), .clear],
                                         center: .center, startRadius: 4, endRadius: 80))
                    .frame(width: 160, height: 160)
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 84, weight: .regular))
                    .foregroundStyle(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color.accentColor.opacity(0.45), radius: 18, y: 8)
            }
            .frame(height: 140)
            .scaleEffect(appeared ? 1 : 0.7)
            .opacity(appeared ? 1 : 0)
            .accessibilityHidden(true)

            Text("Welcome to Denylist")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Take control of your NextDNS protection. Block what you don’t want, allow what you trust, and see who is using your profile, right from your Mac.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
        }
    }

    /// Two columns in the window, one in the narrow popover.
    private var featureGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(Self.features) { feature in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: feature.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(feature.tint)
                        .frame(width: 32, height: 32)
                        .background(feature.tint.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.id).font(.subheadline.weight(.semibold))
                        Text(feature.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Menu bar app or windowed app. Can be changed later in Settings.
    private var modeChoice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("How do you want to use Denylist?", systemImage: "macwindow")
                .font(.headline)
            HStack(spacing: 10) {
                modeCard(.menuBar, systemImage: "menubar.rectangle",
                         detail: "An icon in the menu bar. Opens as a popover.")
                modeCard(.window, systemImage: "macwindow",
                         detail: "A Dock icon and a regular window.")
            }
            Text("You can change this later in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func modeCard(_ mode: AppMode, systemImage: String, detail: String) -> some View {
        let isChosen = chosenMode == mode
        return Button {
            chosenMode = mode
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isChosen ? Color.accentColor : .secondary)
                }
                Text(mode.label).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isChosen ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// The API key field and the actions, in a card below the feature list.
    private var setupCard: some View {
        @Bindable var flow = flow
        return VStack(alignment: .leading, spacing: 12) {
            Label("Connect your NextDNS account", systemImage: "key.fill")
                .font(.headline)

            SecureField("API Key", text: $flow.apiKey, prompt: Text("Paste your API key"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)

            if let message = flow.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(flow.isError ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Link("Get Your API Key", destination: Self.accountURL)
                    .font(.callout)
                Spacer()
                TestKeyButton(flow: flow)
                    .controlSize(.large)
                Button(action: connect) {
                    HStack(spacing: 6) {
                        if flow.isBusy { ProgressView().controlSize(.small) }
                        Text("Continue")
                    }
                    .frame(minWidth: 70)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(flow.isBusy || flow.apiKey.isEmpty)
            }

            Text("Find the key at the bottom of your NextDNS account page. Denylist finds every profile on your account from the key alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1))
    }

    private func connect() {
        guard !flow.isBusy, !flow.apiKey.isEmpty else { return }
        Task {
            guard await flow.save() else { return }
            onConnected()
            // Last, because it rebuilds the interface for the chosen mode.
            preferences.appMode = chosenMode
        }
    }
}
