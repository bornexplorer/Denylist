import SwiftUI

/// "Block" tab: one-tap blocking of services (a grid of tiles) and categories, plus the recreation
/// schedule that lets blocked items through at set hours. Data comes from the same NextDNS
/// `/parentalControl` endpoint as the Control tab's Filtering switches, so it loads once for both.
struct BlockView: View {
    let control: ControlViewModel
    /// False on view-only profiles: everything is shown but nothing can be changed.
    let canEdit: Bool

    /// True while the "Add and Block a service" pop-up is open.
    @State private var showingAddList: Bool
    /// The result of the last attempt to add a service, and whether one is in flight.
    @State private var addMessage: AddMessage?
    @State private var isAdding = false
    /// True while "Reset All" is working: the button shows a spinner and the tab can't scroll.
    @State private var isResetting = false

    private struct AddMessage {
        let text: String
        let isError: Bool
    }

    init(control: ControlViewModel, canEdit: Bool, showAddPopup: Bool = false) {
        self.control = control
        self.canEdit = canEdit
        _showingAddList = State(initialValue: showAddPopup)
    }
    /// The day whose hours are being edited under the 7-day row.
    @State private var selectedDay: Weekday?
    /// Where the Recreation Time card is, so a click anywhere else can close the hours editor.
    @State private var recreationFrame: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tabSpace = "blockTab"
    private static let startOptions = Array(stride(from: 0, through: 1410, by: 30))
    /// End times are offered only after the start, in half-hour steps up to midnight.
    private static func endOptions(after start: Int) -> [Int] {
        Array(stride(from: start + 30, through: 1440, by: 30))
    }
    /// Four across, so the starting grid (11 services and the Add tile) is 4 x 3.
    private static let serviceColumns = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: 5)
    private static let categoryColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    private var parental: ParentalViewModel { control.parental }
    private var state: LoadState { control.state(of: .parental) }

    var body: some View {
        VStack(spacing: 10) {
            // Offline with the last loaded options still on screen: a slim banner, not an error.
            if parental.isOffline && state == .loaded {
                OfflineBanner(savedAt: control.lastLoadedAt) {
                    Task { await control.load(.parental, force: true) }
                }
                .transition(.opacity)
            }

            if let message = control.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch state {
                    case .loaded:
                        loadedContent
                            .disabled(!canEdit)
                    case .failed:
                        failureView
                    case .idle, .loading:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            .scrollDisabled(isResetting)
        }
        // A click anywhere outside the Recreation Time card closes the hours editor.
        .coordinateSpace(name: Self.tabSpace)
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(Self.tabSpace)).onEnded { tap in
            if selectedDay != nil && !recreationFrame.contains(tap.location) { selectedDay = nil }
        })
        // The "Add and Block a service" pop-up floats over the tab on a dimmed backdrop.
        .overlay {
            if showingAddList && state == .loaded {
                addPopup
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showingAddList)
        // Start fresh every time the pop-up is opened.
        .onChange(of: showingAddList) {
            if !showingAddList { addMessage = nil }
        }
        // A profile switch resets the tab to idle; close the pop-up so it doesn't reopen on the new profile.
        .onChange(of: state) { if state == .idle { showingAddList = false } }
        // Fetch on first open. After a profile switch the state returns to idle and this reloads.
        .task(id: state == .idle) {
            if state == .idle { await control.load(.parental) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: parental.services)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: parental.categories)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: parental.times)
    }

    // MARK: Sections

    @ViewBuilder
    private var loadedContent: some View {
        recreationCard

        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Services",
                          subtitle: "Click a service to block it on every device that uses this profile. Click it again to unblock it. Use Add to bring more services here.",
                          showsReset: parental.hasBlocked(.services),
                          resetHelp: "Unblock all services") {
                Task { await parental.resetBlocked(.services) }
            }
            LazyVGrid(columns: Self.serviceColumns, spacing: 10) {
                ForEach(parental.gridServices()) { info in
                    BlockTile(info: info,
                              kind: .services,
                              entry: parental.entry(.services, id: info.id),
                              onToggle: { toggle(info, kind: .services) },
                              onRecreation: { toggleRecreation(info, kind: .services) })
                }
                // Always the last tile: opens the list of services that are not on the grid yet.
                AddServiceTile { showingAddList = true }
            }
        }
        .blockCard()

        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Categories",
                          subtitle: "Block whole kinds of sites at once. Click a category to block it, and click it again to unblock it.",
                          showsReset: parental.hasBlocked(.categories),
                          resetHelp: "Unblock all categories") {
                Task { await parental.resetBlocked(.categories) }
            }
            LazyVGrid(columns: Self.categoryColumns, spacing: 10) {
                // There are only a few categories, so they keep their places when blocked.
                ForEach(parental.rows(.categories)) { info in
                    BlockTile(info: info,
                              kind: .categories,
                              entry: parental.entry(.categories, id: info.id),
                              onToggle: { toggle(info, kind: .categories) },
                              onRecreation: { toggleRecreation(info, kind: .categories) })
                }
            }
        }
        .blockCard()

        // Resets the whole tab: services and categories unblocked, schedule cleared, grid emptied.
        // The button stays (with a spinner) until the reset is done, then fades away.
        Group {
            if parental.hasAnythingToReset || isResetting {
                Button {
                    selectedDay = nil
                    isResetting = true
                    Task {
                        await parental.resetAll()
                        isResetting = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isResetting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        Text("Reset All")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!canEdit || isResetting)
                .help("Unblock everything, clear the schedule and empty the grid")
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: parental.hasAnythingToReset || isResetting)
    }

    /// A pop-up card over a dimmed backdrop for picking services. Picking one adds it to the grid and
    /// blocks it, so it leaves this list. Clicking the backdrop, the close button or pressing Esc closes it.
    private var addPopup: some View {
        let items = parental.addableServices()
        return ZStack {
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .onTapGesture { showingAddList = false }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add and Block a Service")
                            .font(.headline)
                        Text("Choose a service to add it to the grid and block it right away.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        showingAddList = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Close")
                    .accessibilityLabel("Close")
                }

                if items.isEmpty {
                    Text("Every service is already on the grid.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(items) { info in
                                serviceRow(name: info.name,
                                           style: ServiceStyle.style(for: info.id, kind: .services),
                                           id: info.id)
                                if info.id != items.last?.id { Divider() }
                            }
                        }
                    }
                    .frame(maxHeight: 360)
                }

                addMessageSlot
            }
            .padding(16)
            .frame(width: 330)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            .accessibilityAddTraits(.isModal)
        }
        .onExitCommand { showingAddList = false }
    }

    // MARK: Add pop-up helpers

    /// The result of the last add, at the bottom of the pop-up. The space is always reserved (two lines), and
    /// the message only fades in and out inside it, so nothing above it ever moves.
    private var addMessageSlot: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let addMessage {
                Label(addMessage.text,
                      systemImage: addMessage.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(addMessage.isError ? Color.red : Color.green)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.2), value: addMessage?.text)
        .accessibilityElement(children: .combine)
    }

    private func serviceRow(name: String, style: ServiceStyle, id: String) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(style: style, isBlocked: false, size: 36)
            Text(name).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Button("Add & Block") { Task { await add(id: id, label: name) } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isAdding || !canEdit)
                .accessibilityLabel("Add and block \(name)")
        }
        .padding(.vertical, 6)
    }

    /// Adds the service and says how it went. A service NextDNS doesn't accept stays off the grid.
    private func add(id: String, label: String) async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        switch await parental.addToGrid(id) {
        case .added:
            let message = AddMessage(text: "Added and blocked \(label).", isError: false)
            addMessage = message
            // The confirmation fades away by itself (unless a newer message replaced it).
            Task {
                try? await Task.sleep(for: .seconds(3))
                if addMessage?.text == message.text { addMessage = nil }
            }
        case .notAvailable:
            addMessage = AddMessage(text: "“\(label)” isn’t available from NextDNS.", isError: true)
        case .failed(let reason):
            addMessage = AddMessage(text: reason, isError: true)
        }
    }

    @ViewBuilder
    private var failureView: some View {
        if parental.isOffline {
            OfflineBanner(savedAt: nil) { Task { await control.load(.parental) } }
        } else {
            failureMessage
        }
    }

    private var failureMessage: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(control.failures[.parental] ?? "Couldn’t load blocking options.",
                  systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            Button("Try Again") { Task { await control.load(.parental) } }
                .buttonStyle(.borderless)
                .font(.caption)
        }
    }

    /// A section's title with its description under it, and a reset icon at the right edge. The icon is
    /// only there while something in the section is set.
    private func sectionHeader(_ title: String, subtitle: String, showsReset: Bool,
                               resetHelp: String, reset: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if showsReset {
                Button(action: reset) {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .medium))
                        Text("Reset")
                            .font(.system(size: 9))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    // Fills the header's height, so the box is as tall as the title and description.
                    .frame(minWidth: 52, maxHeight: .infinity)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help(resetHelp)
                .accessibilityLabel(resetHelp)
                .transition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Extra room between the header and the section's body.
        .padding(.bottom, 8)
    }

    // MARK: Schedule rows

    private var timezoneRow: some View {
        HStack {
            Text("Time zone")
                .lineLimit(1)
                .fixedSize()
            Spacer()
            Picker("Time zone", selection: Binding(
                get: { parental.timezone },
                set: { value in Task { await parental.setTimezone(value) } }
            )) {
                // Make sure the profile's current zone is selectable even if it isn't in the system list.
                let zones = TimeZone.knownTimeZoneIdentifiers
                let all = zones.contains(parental.timezone) ? zones : [parental.timezone] + zones
                ForEach(all, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    /// Recreation time at the top: the seven days in one row (tap a day to turn it on and pick it),
    /// the hours of the picked day underneath, then the time zone.
    private var recreationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Recreation Time",
                          subtitle: "First block at least one service or category, then click its clock icon to turn it on. Items with the clock on are allowed during the hours you set here.",
                          showsReset: !parental.times.isEmpty,
                          resetHelp: "Clear the schedule") {
                selectedDay = nil
                Task { await parental.clearSchedule() }
            }

            // Only useful once some blocked item has its clock on, so until then the schedule is greyed out.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(Weekday.allCases) { dayChip($0) }
                }

                dayEditor
                timezoneRow
            }
            .disabled(!parental.hasRecreationAllowed)
            .opacity(parental.hasRecreationAllowed ? 1 : 0.4)
            .animation(.easeInOut(duration: 0.15), value: parental.hasRecreationAllowed)
        }
        .blockCard()
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.frame(in: .named(Self.tabSpace)), initial: true) { _, frame in
                    recreationFrame = frame
                }
            }
        }
    }

    /// One column of the 7x1 grid: the day, and its hours when it is on.
    private func dayChip(_ day: Weekday) -> some View {
        let window = parental.window(for: day)
        let isSelected = selectedDay == day && window != nil
        let name = String(day.title.prefix(3))
        return Button {
            if isSelected {
                // Clicking the open day again closes the editor.
                selectedDay = nil
            } else {
                selectedDay = day
                if window == nil { Task { await parental.setDay(day, enabled: true) } }
            }
        } label: {
            VStack(spacing: 3) {
                // The day name is full white; its hours are a softer white, like a description.
                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(window == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
                if let window {
                    Group {
                        Text(RecreationWindow.label12(minutes: window.start, compact: true))
                        Text(RecreationWindow.label12(minutes: window.end, compact: true))
                    }
                    .foregroundStyle(Color.white.opacity(0.7))
                } else {
                    Image(systemName: "plus").font(.caption2)
                    Text(" ")
                }
            }
            .font(.system(size: 10))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(window == nil ? Color.primary.opacity(0.05) : Color.green.opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 10))
            // The open day gets a white ring inside its green tile.
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.white.opacity(0.9), lineWidth: isSelected ? 1.5 : 0)
                .padding(2))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(window == nil ? "Allow \(day.title) hours" : "Edit \(day.title) hours")
        .accessibilityLabel(day.title)
        .accessibilityValue(window.map { "\(RecreationWindow.label12(minutes: $0.start)) to \(RecreationWindow.label12(minutes: $0.end))" } ?? "Off")
    }

    /// Hours of the picked day, with a way to turn the day off again.
    @ViewBuilder
    private var dayEditor: some View {
        dayEditorContent
            // Same height with or without the pickers, so the card doesn't jump when a day opens or closes.
            .frame(minHeight: 26)
    }

    @ViewBuilder
    private var dayEditorContent: some View {
        if let day = selectedDay, let window = parental.window(for: day) {
            HStack(spacing: 6) {
                Text(day.title).fontWeight(.medium)
                Spacer()
                timePicker(selection: window.start, options: Self.startOptions, label: "\(day.title) start") { start in
                    // Moving the start keeps the length of the window, so the end follows it.
                    let end = min(1440, max(start + 30, start + (window.end - window.start)))
                    Task { await parental.setWindow(RecreationWindow(start: start, end: end), for: day) }
                }
                Text("–").foregroundStyle(.secondary)
                // The end can only be after the start.
                timePicker(selection: window.end, options: Self.endOptions(after: window.start), label: "\(day.title) end") { end in
                    Task { await parental.setWindow(RecreationWindow(start: window.start, end: end), for: day) }
                }
                Button {
                    selectedDay = nil
                    Task { await parental.setDay(day, enabled: false) }
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Turn off \(day.title)")
                .accessibilityLabel("Turn off \(day.title)")
            }
        } else {
            // Same size as the open day's name, so the row doesn't change height.
            Text("Click a day to set its hours.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func timePicker(selection: Int, options: [Int], label: String, onChange: @escaping (Int) -> Void) -> some View {
        Picker(label, selection: Binding(get: { selection }, set: onChange)) {
            ForEach(options, id: \.self) { Text(RecreationWindow.label12(minutes: $0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    // MARK: Actions

    private func toggle(_ info: ParentalInfo, kind: ParentalKind) {
        let blocked = parental.isBlocked(kind, id: info.id)
        Task { await parental.setBlocked(!blocked, kind: kind, id: info.id) }
    }

    private func toggleRecreation(_ info: ParentalInfo, kind: ParentalKind) {
        guard let entry = parental.entry(kind, id: info.id) else { return }
        Task { await parental.setRecreation(!entry.recreation, kind: kind, id: info.id) }
    }

}

extension View {
    /// The soft rounded box used for the Recreation Time and Services sections, and the Control tab's.
    func blockCard() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Tiles

/// One service or category. Services are a square icon over their name; categories are wide cards.
/// Unblocked tiles are shown in full color; blocked ones are dimmed with a red "no entry" badge, and a
/// clock button (filled when active) lets a blocked item through during recreation time.
private struct BlockTile: View {
    let info: ParentalInfo
    let kind: ParentalKind
    let entry: ParentalEntry?
    let onToggle: () -> Void
    let onRecreation: () -> Void

    @State private var isHovering = false

    /// Side of a service tile's icon. Small enough for five tiles across the card.
    static let tileIconSize: CGFloat = 44

    private var isBlocked: Bool { entry?.active ?? false }
    private var allowsRecreation: Bool { entry?.recreation ?? false }
    private var style: ServiceStyle { ServiceStyle.style(for: info.id, kind: kind) }

    var body: some View {
        switch kind {
        case .services: serviceTile
        case .categories: categoryCard
        }
    }

    // MARK: Service

    private var serviceTile: some View {
        Button(action: onToggle) {
            VStack(spacing: 4) {
                ServiceIcon(style: style, isBlocked: isBlocked, size: Self.tileIconSize)
                    .overlay(alignment: .bottomTrailing) { blockedBadge.offset(x: 4, y: 4) }
                Text(info.name)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(isBlocked ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(isHovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 12))
            .scaleEffect(isHovering ? 1.04 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        // The clock sits above the tile, as its own button, so it doesn't toggle blocking.
        .overlay(alignment: .topLeading) { clockButton(diameter: 25) }
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .help(isBlocked ? "Blocked – click to unblock \(info.name)" : "Click to block \(info.name)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(info.name)
        .accessibilityValue(isBlocked ? "Blocked" : "Not blocked")
        .accessibilityHint(isBlocked ? "Unblocks \(info.name)" : "Blocks \(info.name)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Category

    private var categoryCard: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    ServiceIcon(style: style, isBlocked: isBlocked, size: 36)
                    // A blocked category has its name struck out instead of a badge.
                    Text(info.name)
                        .font(.callout.weight(.medium))
                        .strikethrough(isBlocked)
                        .lineLimit(2)
                        .foregroundStyle(isBlocked ? .secondary : .primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isBlocked ? "Blocked – click to unblock \(info.name)" : "Click to block \(info.name)")
            .accessibilityLabel(info.name)
            .accessibilityValue(isBlocked ? "Blocked" : "Not blocked")
            .accessibilityHint(isBlocked ? "Unblocks \(info.name)" : "Blocks \(info.name)")

            clockButton
        }
        .padding(8)
        .background(Color.primary.opacity(isHovering ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
    }

    // MARK: Badges

    @ViewBuilder
    private var blockedBadge: some View {
        if isBlocked {
            Image(systemName: "nosign")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.red, in: Circle())
                .overlay(Circle().stroke(.background, lineWidth: 2))
                .accessibilityHidden(true)
        }
    }

    /// Only blocked items can be let through at recreation time.
    @ViewBuilder
    private var clockButton: some View { clockButton(diameter: 26) }

    @ViewBuilder
    private func clockButton(diameter: CGFloat) -> some View {
        if isBlocked {
            Button(action: onRecreation) {
                Image(systemName: allowsRecreation ? "clock.fill" : "clock")
                    .font(.system(size: diameter * 0.5, weight: .semibold))
                    // Selected: white clock on a green disc. Not selected: grey clock on a soft disc.
                    .foregroundStyle(allowsRecreation ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                    .frame(width: diameter, height: diameter)
                    .background(allowsRecreation ? AnyShapeStyle(Color.green) : AnyShapeStyle(.regularMaterial), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(allowsRecreation ? "Allowed during recreation time" : "Blocked all the time – click to allow during recreation time")
            .accessibilityLabel("Allow \(info.name) during recreation time")
            .accessibilityValue(allowsRecreation ? "On" : "Off")
        }
    }
}

/// The last tile of the services grid. Not a service: it opens the list for adding more.
private struct AddServiceTile: View {
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: BlockTile.tileIconSize * 0.25, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(.secondary)
                    .frame(width: BlockTile.tileIconSize, height: BlockTile.tileIconSize)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                Text("Add")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(isHovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 12))
            .scaleEffect(isHovering ? 1.04 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .help("Add a service to the grid")
        .accessibilityLabel("Add a service")
    }
}

/// The rounded square: the supplied logo if the app has one, otherwise a colored tile with a symbol or monogram.
private struct ServiceIcon: View {
    let style: ServiceStyle
    let isBlocked: Bool
    /// Side of the square. Corner radius, padding and glyph size all follow from it, so every tile in a
    /// grid has the same shape and the same breathing room.
    let size: CGFloat

    private var logo: String? {
        guard let name = style.assetName, NSImage(named: name) != nil else { return nil }
        return name
    }

    var body: some View {
        let color = Color(hex: style.colorHex) ?? .gray
        // App Store icons are full-bleed squares, so a logo fills the whole tile and the tile's rounded
        // corners (the same curve iOS app icons use) cut it to shape.
        let shape = RoundedRectangle(cornerRadius: size * (logo == nil ? 0.25 : 0.2237), style: .continuous)
        let glyphBox = size * 0.5
        ZStack {
            if let logo {
                // App Store icons have a thin border at the edge. Drawing the image a little larger than the
                // tile (2.5 pt on each side) pushes that border outside the clip.
                Image(logo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size + 5, height: size + 5)
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else {
                shape.fill(color.gradient)
                if let symbol = style.symbol {
                    // Every symbol is scaled to fit the same box, whatever its natural proportions.
                    Image(systemName: symbol)
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.semibold)
                        .frame(width: glyphBox, height: glyphBox)
                        .foregroundStyle(style.prefersDarkText ? Color.black.opacity(0.75) : .white)
                } else {
                    // A single letter can be bigger than a pair.
                    Text(style.monogram)
                        .font(.system(size: size * (style.monogram.count == 1 ? 0.55 : 0.36), weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(width: size * 0.7)
                        .foregroundStyle(style.prefersDarkText ? Color.black.opacity(0.75) : .white)
                }
            }
        }
        .frame(width: size, height: size)
        .saturation(isBlocked ? 0 : 1) // blocked: black and white
        .opacity(isBlocked ? 0.55 : 1)
        .accessibilityHidden(true)
    }
}

#Preview("Add and Block pop-up") {
    let settings = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "PreviewSettings.plist"))
    let logs = LogStore()
    let control = ControlViewModel(parental: ParentalViewModel(settings: settings, logs: logs),
                                   security: SecurityViewModel(settings: settings, logs: logs))
    return BlockView(control: control, canEdit: true, showAddPopup: true)
        .padding()
        .frame(width: 380, height: 600)
}

#Preview("Block") {
    // No credentials: the view model reports an empty, loaded state, so every tile shows as unblocked.
    let settings = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "PreviewSettings.plist"))
    let logs = LogStore()
    let control = ControlViewModel(parental: ParentalViewModel(settings: settings, logs: logs),
                                   security: SecurityViewModel(settings: settings, logs: logs))
    return BlockView(control: control, canEdit: true)
        .padding()
        .frame(width: 380, height: 600)
}
